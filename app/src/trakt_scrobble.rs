//! Forwards stremio-core player/Trakt events to the Stremio events API.
//! Stremio scrobbles to Trakt server-side from these events, so dropping
//! them (as the desktop shell used to) means Trakt never updates.

use std::sync::LazyLock;

use core_env::DesktopEnv;
use stremio_core::{analytics::Analytics, runtime::msg::Event};

use crate::app_model::AppModel;

static ANALYTICS: LazyLock<Analytics<DesktopEnv>> = LazyLock::new(Analytics::default);

fn event_name_and_data(event: &Event) -> Option<(&'static str, serde_json::Value)> {
    use serde_json::json;
    Some(match event {
        Event::TraktPlaying { context } => ("traktPlaying", json!({ "player": context })),
        Event::TraktPaused { context } => ("traktPaused", json!({ "player": context })),
        Event::PlayerPlaying { context, load_time } => (
            "playerPlaying",
            json!({ "loadTime": load_time, "player": context }),
        ),
        Event::PlayerStopped { context } => ("playerStopped", json!({ "player": context })),
        Event::PlayerEnded {
            context,
            is_binge_enabled,
            is_playing_next_video,
        } => (
            "playerEnded",
            json!({ "player": context, "isBingeEnabled": is_binge_enabled, "isPlayingNextVideo": is_playing_next_video }),
        ),
        _ => return None,
    })
}

pub fn forward(event: &Event, model: &AppModel) {
    let Some((name, data)) = event_name_and_data(event) else {
        return;
    };
    tracing::debug!(event = name, "queueing Stremio player event");
    ANALYTICS.emit(
        name.to_owned(),
        data,
        &model.ctx,
        &model.streaming_server,
        "/player",
    );
    // Drain the queue; a batch still in flight makes send_next_batch a no-op,
    // so retry a few times to make sure stop/pause events are not stranded.
    core_env::spawn_on_runtime(async {
        for _ in 0..6 {
            ANALYTICS.send_next_batch().await;
            tokio::time::sleep(std::time::Duration::from_secs(2)).await;
        }
    });
}
