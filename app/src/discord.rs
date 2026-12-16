use discord_rich_presence::{DiscordIpc, DiscordIpcClient, activity};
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

// discord-rich-presence only writes SET_ACTIVITY. Drain its reply on the
// dedicated worker so a long session cannot fill the Windows pipe.
fn activity_reply(client: &mut impl DiscordIpc) -> Result<(), String> {
    loop {
        let (opcode, reply) = client.recv().map_err(|e| e.to_string())?;
        match opcode {
            3 => client.send(reply, 4).map_err(|e| e.to_string())?,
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
                if let Err(error) = current_client
                    .clear_activity()
                    .map_err(|e| e.to_string())
                    .and_then(|_| activity_reply(current_client))
                {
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

        let mut next_client = DiscordIpcClient::new(DISCORD_APP_ID);
        match next_client.connect() {
            Ok(()) => {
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

        let mut payload = activity::Activity::new()
            .activity_type(activity::ActivityType::Watching)
            .state(&activity_state.state)
            .details(&activity_state.details);
        payload = payload.assets(
            activity::Assets::new()
                .large_image(
                    activity_state
                        .large_image
                        .as_deref()
                        .unwrap_or("stremio_logo"),
                )
                .large_text("Stremio Native OLED by Lycro0"),
        );

        let timestamps = match (activity_state.start_timestamp, activity_state.end_timestamp) {
            (Some(start), Some(end)) => Some(activity::Timestamps::new().start(start).end(end)),
            (Some(start), None) => Some(activity::Timestamps::new().start(start)),
            (None, Some(end)) => Some(activity::Timestamps::new().end(end)),
            (None, None) => None,
        };
        if let Some(timestamps) = timestamps {
            payload = payload.timestamps(timestamps);
        }

        if let Err(error) = current_client
            .set_activity(payload)
            .map_err(|e| e.to_string())
            .and_then(|_| activity_reply(current_client))
        {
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
            if let Err(error) = current_client.close() {
                tracing::error!(%error, "Discord RPC disconnect failed");
            }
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
