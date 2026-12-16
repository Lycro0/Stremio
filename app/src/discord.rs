use serde_json::{Value, json};
use std::io::{Read, Write};
use std::{
    sync::mpsc::{self, RecvTimeoutError, Sender},
    time::{Duration, Instant},
};

const DISCORD_APP_ID: &str = "1452620752263319665";
const INITIAL_RETRY_DELAY: Duration = Duration::from_secs(2);
const MAX_RETRY_DELAY: Duration = Duration::from_secs(30);
// Re-send the current activity periodically. A dead pipe (Discord restarted)
// is only detected on write, so without this a long uninterrupted episode
// never reconnects and the status stays blank.
const HEARTBEAT: Duration = Duration::from_secs(15);

#[derive(Clone)]
struct ActivityState {
    state: String,
    details: String,
    large_image: Option<String>,
    start_timestamp: Option<i64>,
    end_timestamp: Option<i64>,
}

enum DiscordCommand {
    Connect,
    Disconnect,
    SetActivity(ActivityState),
    ClearActivity,
}

struct DiscordWorker {
    client: Option<DiscordIpcClient>,
    enabled: bool,
    desired_activity: Option<ActivityState>,
    next_retry_at: Instant,
    retry_delay: Duration,
}

trait IpcStream: Read + Write + Send {}
impl<T: Read + Write + Send> IpcStream for T {}

/// One connection per Discord IPC endpoint. Modded or multiple Discord
/// clients can listen on discord-ipc-1/2/..., and the one the user sees is not
/// necessarily the first, so activity is published to every endpoint.
struct DiscordIpcClient {
    pipes: Vec<(usize, Box<dyn IpcStream>)>,
}

fn ipc_send(stream: &mut dyn IpcStream, opcode: u32, payload: &Value) -> Result<(), String> {
    let data = serde_json::to_vec(payload).map_err(|e| e.to_string())?;
    let mut frame = Vec::with_capacity(8 + data.len());
    frame.extend_from_slice(&opcode.to_le_bytes());
    frame.extend_from_slice(&(data.len() as u32).to_le_bytes());
    frame.extend_from_slice(&data);
    stream
        .write_all(&frame)
        .map_err(|e| format!("failed to write to IPC socket: {e}"))?;
    stream.flush().map_err(|e| e.to_string())
}

fn ipc_recv(stream: &mut dyn IpcStream) -> Result<(u32, Value), String> {
    let mut header = [0u8; 8];
    stream
        .read_exact(&mut header)
        .map_err(|e| format!("failed to read IPC socket: {e}"))?;
    let opcode = u32::from_le_bytes([header[0], header[1], header[2], header[3]]);
    let len = u32::from_le_bytes([header[4], header[5], header[6], header[7]]) as usize;
    if len > 1 << 20 {
        return Err("oversized IPC frame".into());
    }
    let mut body = vec![0u8; len];
    stream
        .read_exact(&mut body)
        .map_err(|e| format!("failed to read IPC socket: {e}"))?;
    Ok((opcode, serde_json::from_slice(&body).unwrap_or(Value::Null)))
}

#[cfg(windows)]
fn open_endpoint(index: usize) -> Option<Box<dyn IpcStream>> {
    std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open(format!(r"\\?\pipe\discord-ipc-{index}"))
        .ok()
        .map(|file| Box::new(file) as Box<dyn IpcStream>)
}

#[cfg(unix)]
fn open_endpoint(index: usize) -> Option<Box<dyn IpcStream>> {
    let mut dirs: Vec<String> = ["XDG_RUNTIME_DIR", "TMPDIR", "TMP", "TEMP"]
        .iter()
        .filter_map(|key| std::env::var(key).ok())
        .collect();
    dirs.push("/tmp".into());
    let mut candidates = Vec::new();
    for dir in dirs {
        candidates.push(format!("{dir}/discord-ipc-{index}"));
        candidates.push(format!("{dir}/app/com.discordapp.Discord/discord-ipc-{index}"));
        candidates.push(format!("{dir}/snap.discord/discord-ipc-{index}"));
    }
    candidates
        .into_iter()
        .find_map(|path| std::os::unix::net::UnixStream::connect(path).ok())
        .map(|stream| Box::new(stream) as Box<dyn IpcStream>)
}

impl DiscordIpcClient {
    fn connect() -> Result<Self, String> {
        let mut pipes = Vec::new();
        for index in 0..10 {
            let Some(mut stream) = open_endpoint(index) else {
                continue;
            };
            let ready = ipc_send(
                stream.as_mut(),
                0,
                &json!({"v": 1, "client_id": DISCORD_APP_ID}),
            )
            .and_then(|_| ipc_recv(stream.as_mut()));
            match ready {
                Ok((1, reply)) if reply["evt"] == "READY" => {
                    tracing::info!(endpoint = index, "Discord IPC endpoint ready");
                    pipes.push((index, stream));
                }
                Ok(_) => tracing::warn!(endpoint = index, "Discord IPC endpoint refused handshake"),
                Err(error) => {
                    tracing::warn!(endpoint = index, %error, "Discord IPC handshake failed")
                }
            }
        }
        if pipes.is_empty() {
            return Err("no Discord IPC endpoint accepted the handshake".into());
        }
        Ok(Self { pipes })
    }

    /// Sends the activity (or null to clear) to every endpoint. Endpoints that
    /// fail are dropped; the call only fails when none remain.
    fn send_activity(&mut self, activity: Value) -> Result<(), String> {
        let nonce = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let payload = json!({
            "cmd": "SET_ACTIVITY",
            "args": {"pid": std::process::id(), "activity": activity},
            "nonce": nonce.to_string(),
        });
        let mut last_error = None;
        self.pipes.retain_mut(|(index, stream)| {
            match ipc_send(stream.as_mut(), 1, &payload).and_then(|_| activity_reply(stream.as_mut())) {
                Ok(()) => true,
                Err(error) => {
                    tracing::warn!(endpoint = *index, %error, "Discord IPC endpoint dropped");
                    last_error = Some(error);
                    false
                }
            }
        });
        if self.pipes.is_empty() {
            Err(last_error.unwrap_or_else(|| "no Discord IPC endpoint".into()))
        } else {
            Ok(())
        }
    }

    fn close(&mut self) {
        for (_, stream) in &mut self.pipes {
            let _ = ipc_send(stream.as_mut(), 2, &json!({}));
        }
        self.pipes.clear();
    }
}

// Drain the SET_ACTIVITY reply so a long session cannot fill the pipe.
fn activity_reply(client: &mut dyn IpcStream) -> Result<(), String> {
    loop {
        let (opcode, reply) = ipc_recv(client)?;
        match opcode {
            3 => ipc_send(client, 4, &reply)?,
            1 if reply["evt"] == "ERROR" => {
                return Err(format!(
                    "Discord rejected activity ({})",
                    reply["data"]["code"]
                ));
            }
            1 if reply["cmd"] == "SET_ACTIVITY" => return Ok(()),
            1 | 4 => continue,
            _ => return Err("Discord closed activity connection".into()),
        }
    }
}

impl DiscordWorker {
    fn new() -> Self {
        Self {
            client: None,
            enabled: false,
            desired_activity: None,
            next_retry_at: Instant::now(),
            retry_delay: INITIAL_RETRY_DELAY,
        }
    }

    fn handle(&mut self, command: DiscordCommand) {
        match command {
            DiscordCommand::Connect => {
                let was_enabled = self.enabled;
                self.enabled = true;
                if !was_enabled {
                    self.next_retry_at = Instant::now();
                }
                self.connect_if_due(!was_enabled);
            }
            DiscordCommand::Disconnect => self.disconnect(),
            DiscordCommand::SetActivity(activity) => {
                self.desired_activity = Some(activity.clone());
                if self.client.is_some() {
                    self.publish_activity(&activity);
                } else {
                    // A media, pause, or resume transition is also a reconnect
                    // opportunity. The deadline prevents rapid state bursts from
                    // hammering Discord's IPC endpoint.
                    self.connect_if_due(false);
                }
            }
            DiscordCommand::ClearActivity => {
                self.desired_activity = None;
                let Some(current_client) = self.client.as_mut() else {
                    return;
                };
                if let Err(error) = current_client.send_activity(Value::Null) {
                    tracing::error!(%error, "Discord RPC clear activity failed");
                    self.mark_connection_lost();
                }
            }
        }
    }

    fn retry_wait(&self) -> Option<Duration> {
        if !self.enabled {
            return None;
        }
        if self.client.is_none() {
            return Some(self.next_retry_at.saturating_duration_since(Instant::now()));
        }
        self.desired_activity.is_some().then_some(HEARTBEAT)
    }

    fn heartbeat(&mut self) {
        if self.client.is_some()
            && let Some(activity) = self.desired_activity.clone()
        {
            self.publish_activity(&activity);
        }
    }

    fn connect_if_due(&mut self, force: bool) {
        if !self.enabled || self.client.is_some() {
            return;
        }
        if !force && Instant::now() < self.next_retry_at {
            return;
        }

        match DiscordIpcClient::connect() {
            Ok(next_client) => {
                tracing::info!("Discord RPC connected successfully");
                self.client = Some(next_client);
                self.retry_delay = INITIAL_RETRY_DELAY;
                self.next_retry_at = Instant::now();
                if let Some(activity) = self.desired_activity.clone() {
                    self.publish_activity(&activity);
                }
            }
            Err(error) => {
                let retry_delay = self.schedule_retry();
                tracing::warn!(
                    %error,
                    retry_in_seconds = retry_delay.as_secs(),
                    "Discord RPC connection unavailable; retry scheduled"
                );
            }
        }
    }

    fn publish_activity(&mut self, activity_state: &ActivityState) {
        let Some(current_client) = self.client.as_mut() else {
            return;
        };

        let mut payload = json!({
            "type": 3,
            "state": activity_state.state,
            "details": activity_state.details,
            "assets": {
                "large_image": activity_state.large_image.as_deref().unwrap_or("stremio_logo"),
                "large_text": "Stremio Native OLED by Lycro0",
            },
        });
        let mut timestamps = serde_json::Map::new();
        if let Some(start) = activity_state.start_timestamp {
            timestamps.insert("start".into(), json!(start));
        }
        if let Some(end) = activity_state.end_timestamp {
            timestamps.insert("end".into(), json!(end));
        }
        if !timestamps.is_empty() {
            payload["timestamps"] = Value::Object(timestamps);
        }

        if let Err(error) = current_client.send_activity(payload) {
            tracing::error!(%error, "Discord RPC set activity failed");
            self.mark_connection_lost();
        }
    }

    fn mark_connection_lost(&mut self) {
        self.client = None;
        self.schedule_retry();
    }

    fn schedule_retry(&mut self) -> Duration {
        let delay = self.retry_delay;
        self.next_retry_at = Instant::now() + delay;
        self.retry_delay = self.retry_delay.saturating_mul(2).min(MAX_RETRY_DELAY);
        delay
    }

    fn disconnect(&mut self) {
        self.enabled = false;
        self.desired_activity = None;
        self.retry_delay = INITIAL_RETRY_DELAY;
        self.next_retry_at = Instant::now();
        if let Some(mut current_client) = self.client.take() {
            tracing::info!("Discord RPC disconnecting");
            current_client.close();
        }
    }
}

pub struct DiscordRpc {
    commands: Sender<DiscordCommand>,
}

impl Default for DiscordRpc {
    fn default() -> Self {
        Self::new()
    }
}

impl DiscordRpc {
    pub fn new() -> Self {
        let (commands, receiver) = mpsc::channel();

        std::thread::spawn(move || {
            let mut worker = DiscordWorker::new();
            loop {
                let command = match worker.retry_wait() {
                    Some(wait) => match receiver.recv_timeout(wait) {
                        Ok(command) => Some(command),
                        Err(RecvTimeoutError::Timeout) => {
                            worker.heartbeat();
                            None
                        }
                        Err(RecvTimeoutError::Disconnected) => break,
                    },
                    None => match receiver.recv() {
                        Ok(command) => Some(command),
                        Err(_) => break,
                    },
                };
                if let Some(command) = command {
                    worker.handle(command);
                }
                worker.connect_if_due(false);
            }
            worker.disconnect();
        });

        Self { commands }
    }

    pub fn connect(&self) -> Result<(), String> {
        self.send(DiscordCommand::Connect)
    }

    pub fn disconnect(&self) -> Result<(), String> {
        self.send(DiscordCommand::Disconnect)
    }

    pub fn set_activity(
        &self,
        state: &str,
        details: &str,
        large_image: Option<&str>,
        start_timestamp: Option<i64>,
        end_timestamp: Option<i64>,
    ) -> Result<(), String> {
        self.send(DiscordCommand::SetActivity(ActivityState {
            state: state.to_string(),
            details: details[..details.floor_char_boundary(128)].to_string(),
            large_image: large_image.map(ToString::to_string),
            start_timestamp,
            end_timestamp,
        }))
    }

    pub fn clear_activity(&self) -> Result<(), String> {
        self.send(DiscordCommand::ClearActivity)
    }

    fn send(&self, command: DiscordCommand) -> Result<(), String> {
        self.commands
            .send(command)
            .map_err(|e| format!("Failed to send Discord command: {e}"))
    }
}
