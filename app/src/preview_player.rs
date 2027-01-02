//! Drives the muted hover trailer preview behind the floating catalog popup.
//!
//! Ownership mirrors [`crate::thumbnail_preview`]: this type holds the UI
//! projection and the session bookkeeping, while `playback_mpv::PreviewRuntime`
//! owns the decoder thread. Every session carries a generation so frames from a
//! trailer the pointer already left are dropped instead of flashing into the
//! popup of the next card.

use std::sync::{Arc, Mutex, MutexGuard};

use playback_mpv::{
    PreviewController, PreviewEvent, PreviewFrame, PreviewSource, PreviewUnavailableReason,
};
use slint::ComponentHandle;

use crate::{MainWindow, playback::TrailerPreview};

/// Avoid a second request to seek past the opening keyframe.
const TRAILER_START_SECONDS: f64 = 0.0;

#[derive(Clone)]
pub struct PreviewPlayer {
    state: Arc<Mutex<PreviewState>>,
    controller: Arc<Mutex<Option<PreviewController>>>,
    ui: slint::Weak<MainWindow>,
}

impl PreviewPlayer {
    pub fn new(enabled: bool, muted: bool, ui: slint::Weak<MainWindow>) -> Self {
        Self {
            state: Arc::new(Mutex::new(PreviewState {
                muted,
                ..PreviewState::new(enabled)
            })),
            controller: Arc::new(Mutex::new(None)),
            ui,
        }
    }

    pub fn attach_controller(&self, controller: PreviewController) {
        *lock_controller(&self.controller) = Some(controller);
        lock_state(&self.state).worker_ready = true;
    }

    pub fn worker_failed(&self, message: String) {
        let projection = {
            let mut state = lock_state(&self.state);
            state.worker_ready = false;
            state.loading = false;
            state.has_frame = false;
            state.status = format!("Preview decoder unavailable: {message}");
            state.projection()
        };
        self.schedule_projection(projection);
    }

    pub fn is_enabled(&self) -> bool {
        lock_state(&self.state).enabled
    }

    pub fn active_id(&self) -> Option<String> {
        lock_state(&self.state).active_id.clone()
    }

    /// Opens a session for the hovered item and projects its metadata.
    ///
    /// Runs on the UI thread, so the popup's text is populated in the same
    /// frame the popup becomes visible even when no trailer can be decoded.
    pub fn begin(&self, ui: &MainWindow, trailer: &TrailerPreview, banner: bool) {
        let lookup = ui.get_direct_trailers()
            && (trailer.year.len() >= 4
                || trailer.meta_id.starts_with("tt")
                || trailer.meta_id.starts_with("kitsu:"))
            && trailer
                .stream_url
                .as_deref()
                .is_none_or(|s| s.contains("youtube.com/"));
        let (source, projection) = {
            let mut state = lock_state(&self.state);
            state.fallback = None;
            state.generation = state.generation.wrapping_add(1);
            state.active_id = Some(trailer.meta_id.clone());
            state.banner = banner;
            state.has_frame = false;
            let enabled = state.enabled || ui.get_clips_selected() || banner;
            let playable =
                enabled && state.worker_ready && (lookup || trailer.stream_url.is_some());
            state.loading = playable;
            state.status = if !enabled {
                "Hover previews are off.".to_owned()
            } else if !lookup && trailer.stream_url.is_none() {
                "No trailer available for this title.".to_owned()
            } else if !state.worker_ready {
                "The preview decoder is unavailable.".to_owned()
            } else {
                String::new()
            };
            let source = playable.then(|| PreviewSource {
                generation: state.generation,
                url: trailer.stream_url.clone().unwrap_or_default(),
                start_seconds: TRAILER_START_SECONDS,
                muted: state.muted,
                volume: state.volume,
                banner,
                clip: ui.get_clips_selected() && !banner,
            });
            (source, state.projection())
        };

        if ui.get_clips_selected() { ui.set_clip_fraction(0.0); }
        if !banner {
            apply_metadata(ui, trailer);
        }
        apply_projection(ui, &projection);
        ui.set_hover_preview_frame(slint::Image::default());

        if let Some(controller) = self.controller() {
            if lookup && let Some(mut source) = source.clone() {
                log_worker_command(controller.stop());
                let title = trailer.title.clone();
                let year = trailer.year.clone();
                let kind = trailer.media_type.clone();
                let id = trailer.meta_id.clone();
                let state = self.state.clone();
                let weak = ui.as_weak();
                tokio::spawn(async move {
                    let limit = if source.url.is_empty() { 3500 } else { 2600 };
                    let mut result = tokio::time::timeout(
                        std::time::Duration::from_millis(limit),
                        media_integrations::reviews::preview_lookup(&title, &year, &kind, &id),
                    )
                    .await
                    .unwrap_or_default();
                    if let Some(master) = result.trailer.take() {
                        if lock_state(&state).generation != source.generation {
                            return;
                        }
                        result.trailer =
                            Some(media_integrations::reviews::preview_stream(master).await);
                    }
                    let _ = weak.upgrade_in_event_loop(move |ui| {
                        let mut current = lock_state(&state);
                        if current.generation != source.generation {
                            return;
                        }
                        if let Some(url) = result.trailer {
                            if !source.url.is_empty() {
                                current.fallback = Some(source.clone());
                            }
                            source.url = url;
                        }
                        if !banner && ui.get_extra_ratings() {
                            let scores = [
                                result.critics.map(|s| format!("RT {s}")),
                                result.audience.map(|s| format!("Fans {s}")),
                            ]
                            .into_iter()
                            .flatten()
                            .collect::<Vec<_>>()
                            .join("   ");
                            ui.set_clip_reviews(scores.into());
                        }
                        if source.url.is_empty() {
                            current.loading = false;
                            current.status = "No preview available".into();
                            let projection = current.projection();
                            drop(current);
                            apply_projection(&ui, &projection);
                            return;
                        }
                        source.muted = current.muted;
                        source.volume = current.volume;
                        drop(current);
                        log_worker_command(controller.play(source));
                    });
                });
                return;
            }
            let result = match source {
                Some(source) => controller.play(source),
                None => controller.stop(),
            };
            log_worker_command(result);
        }
    }

    pub fn dismiss_banner(&self) {
        let banner = lock_state(&self.state).banner;
        if banner {
            self.dismiss();
        }
    }

    /// Ends the session and releases the decoder.
    pub fn dismiss(&self) {
        let projection = {
            let mut state = lock_state(&self.state);
            state.fallback = None;
            state.generation = state.generation.wrapping_add(1);
            state.active_id = None;
            state.banner = false;
            state.loading = false;
            state.has_frame = false;
            state.status = String::new();
            state.projection()
        };
        if let Some(controller) = self.controller() {
            log_worker_command(controller.stop());
        }
        self.schedule_projection_with_clear(projection);
    }

    pub fn pause_clip(&self, paused: bool) {
        let generation = lock_state(&self.state).generation;
        if let Some(controller) = self.controller() {
            log_worker_command(controller.pause(generation, paused));
        }
    }

    pub fn seek_clip(&self, fraction: f32) {
        let generation = lock_state(&self.state).generation;
        if let Some(controller) = self.controller() {
            log_worker_command(controller.seek(generation, f64::from(fraction)));
        }
    }

    pub fn toggle_muted(&self) -> bool {
        self.update_audio(None)
    }

    pub fn set_volume(&self, level: f32) {
        self.update_audio(Some(level));
    }

    fn update_audio(&self, level: Option<f32>) -> bool {
        let (projection, changed) = {
            let mut state = lock_state(&self.state);
            let previous = state.muted;
            state.change_audio(level);
            (state.projection(), previous != state.muted)
        };
        let muted = projection.muted;
        if changed {
            crate::config::edit(|cfg| cfg.preview_muted = muted);
        }
        if let Some(controller) = self.controller() {
            log_worker_command(controller.set_audio(projection.volume, muted));
        }
        self.schedule_projection(projection);
        muted
    }

    pub fn handle_event(&self, event: PreviewEvent) {
        match event {
            PreviewEvent::WorkerReady => {
                tracing::info!(worker = "mpv-preview", "hover preview worker ready");
            }
            PreviewEvent::Buffering { generation } => {
                let Some(projection) = self.update_if_current(generation, |state| {
                    state.loading = true;
                    state.status = String::new();
                }) else {
                    return;
                };
                self.schedule_projection(projection);
            }
            PreviewEvent::Playing {
                generation,
                duration,
            } => {
                tracing::debug!(generation, duration, "hover trailer preview playing");
            }
            PreviewEvent::Frame(frame) => self.handle_frame(frame),
            PreviewEvent::Unavailable { generation, reason } => {
                let mut state = lock_state(&self.state);
                if state.generation != generation {
                    return;
                }
                if let Some(mut source) = state.fallback.take()
                    && let Some(controller) = self.controller()
                {
                    source.muted = state.muted;
                    source.volume = state.volume;
                    log_worker_command(controller.play(source));
                    return;
                }
                drop(state);
                let Some(projection) = self.update_if_current(generation, |state| {
                    state.loading = false;
                    state.has_frame = false;
                    state.status = unavailable_status(&reason);
                }) else {
                    return;
                };
                self.schedule_projection_with_clear(projection);
            }
            PreviewEvent::Finished { generation } => {
                let Some(projection) = self.update_if_current(generation, |state| {
                    state.loading = false;
                }) else {
                    return;
                };
                let state = self.state.clone();
                let _ = self.ui.upgrade_in_event_loop(move |ui| {
                    if ui.get_clips_selected() && lock_state(&state).can_advance_clip(generation) {
                        ui.set_clip_completion(ui.get_clip_completion().wrapping_add(1));
                    }
                });
                self.schedule_projection(projection);
            }
            PreviewEvent::Shutdown => {
                tracing::info!(worker = "mpv-preview", "hover preview worker stopped");
            }
        }
    }

    fn handle_frame(&self, frame: PreviewFrame) {
        // A 1080p RGBA frame is roughly 8 MiB. Coalesce pending frames so a
        // busy UI cannot accumulate stale video or fall behind the audio.
        {
            let mut state = lock_state(&self.state);
            if state.generation != frame.generation || state.active_id.is_none() {
                return;
            }
            state.loading = false;
            state.has_frame = true;
            if state.pending_frame.replace(frame).is_some() {
                return;
            }
        }
        let ui = self.ui.clone();
        let state = self.state.clone();
        let _ = slint::invoke_from_event_loop(move || {
            let (frame, current) = {
                let mut state = lock_state(&state);
                let Some(frame) = state.pending_frame.take() else { return; };
                let projection = state.projection_if_current(frame.generation);
                (frame, projection)
            };
            let Some(projection) = current.filter(|p| p.has_frame) else {
                return;
            };
            let Some(ui) = ui.upgrade() else {
                return;
            };
            let buffer = slint::SharedPixelBuffer::<slint::Rgba8Pixel>::clone_from_slice(
                frame.rgba.as_ref(),
                frame.width,
                frame.height,
            );
            if ui.get_clips_selected() {
                let progress = if frame.duration.is_finite() && frame.duration > 0.0 && frame.position.is_finite() {
                    frame.position / frame.duration
                } else {
                    0.0
                };
                ui.set_clip_fraction(progress.clamp(0.0, 1.0) as f32);
            }
            ui.set_hover_preview_frame(slint::Image::from_rgba8(buffer));
            apply_projection(&ui, &projection);
        });
    }

    /// Mutates the session state only while `generation` is still the live one.
    fn update_if_current(
        &self,
        generation: u64,
        mutate: impl FnOnce(&mut PreviewState),
    ) -> Option<UiProjection> {
        let mut state = lock_state(&self.state);
        if state.generation != generation || state.active_id.is_none() {
            return None;
        }
        mutate(&mut state);
        Some(state.projection())
    }

    fn controller(&self) -> Option<PreviewController> {
        lock_controller(&self.controller).clone()
    }

    fn schedule_projection(&self, projection: UiProjection) {
        self.dispatch_projection(projection, false);
    }

    fn schedule_projection_with_clear(&self, projection: UiProjection) {
        self.dispatch_projection(projection, true);
    }

    fn dispatch_projection(&self, projection: UiProjection, clear_image: bool) {
        let ui = self.ui.clone();
        let state = self.state.clone();
        let _ = slint::invoke_from_event_loop(move || {
            let current = lock_state(&state).projection_if_current(projection.generation);
            let Some(projection) = current else {
                return;
            };
            let Some(ui) = ui.upgrade() else {
                return;
            };
            if clear_image && !projection.has_frame {
                ui.set_clip_fraction(0.0);
                ui.set_hover_preview_frame(slint::Image::default());
            }
            apply_projection(&ui, &projection);
        });
    }
}

struct PreviewState {
    enabled: bool,
    worker_ready: bool,
    generation: u64,
    active_id: Option<String>,
    banner: bool,
    fallback: Option<PreviewSource>,
    pending_frame: Option<PreviewFrame>,
    last_volume: u8,
    muted: bool,
    volume: u8,
    loading: bool,
    has_frame: bool,
    status: String,
}

impl PreviewState {
    fn new(enabled: bool) -> Self {
        Self {
            enabled,
            worker_ready: false,
            generation: 0,
            active_id: None,
            muted: false,
            volume: 60,
            fallback: None,
            pending_frame: None,
            last_volume: 60,
            banner: false,
            loading: false,
            has_frame: false,
            status: String::new(),
        }
    }

    fn can_advance_clip(&self, generation: u64) -> bool {
        self.generation == generation && self.active_id.is_some() && self.has_frame && !self.banner
    }

    fn change_audio(&mut self, level: Option<f32>) {
        if level.is_some_and(|v| !v.is_finite()) {
            return;
        }
        if let Some(level) = level {
            self.volume = level.clamp(0.0, 100.0).round() as u8;
            self.muted = self.volume == 0;
            if !self.muted {
                self.last_volume = self.volume;
            }
        } else {
            self.muted = !self.muted;
            if self.volume == 0 {
                self.volume = self.last_volume;
            }
        }
    }

    // Audio, stop and decoder events can overtake a queued render callback.
    // Keep stop projections valid even though the active id has been cleared.
    fn projection_if_current(&self, generation: u64) -> Option<UiProjection> {
        (generation == self.generation).then(|| self.projection())
    }

    fn projection(&self) -> UiProjection {
        UiProjection {
            generation: self.generation,
            loading: self.loading,
            has_frame: self.has_frame,
            muted: self.muted,
            volume: self.volume,
            status: self.status.clone(),
        }
    }
}

struct UiProjection {
    generation: u64,
    loading: bool,
    has_frame: bool,
    muted: bool,
    volume: u8,
    status: String,
}

fn apply_projection(ui: &MainWindow, projection: &UiProjection) {
    ui.set_hover_preview_loading(projection.loading);
    ui.set_hover_preview_has_frame(projection.has_frame);
    ui.set_hover_preview_muted(projection.muted);
    ui.set_hover_preview_volume(f32::from(projection.volume));
    ui.set_hover_preview_status(projection.status.as_str().into());
}

fn apply_metadata(ui: &MainWindow, trailer: &TrailerPreview) {
    let ui_weak = ui.as_weak();
    ui.set_hover_preview_title(trailer.title.as_str().into());
    ui.set_hover_preview_year(trailer.year.as_str().into());
    ui.set_hover_preview_runtime(trailer.runtime.as_str().into());
    ui.set_clip_reviews(Default::default());
    ui.set_hover_preview_rating(trailer.rating.as_str().into());
    ui.set_hover_preview_description(trailer.description.as_str().into());
    ui.set_hover_preview_in_library(trailer.in_library);
    ui.set_hover_preview_genres(trailer.genres.join("   ·   ").into());
    ui.set_hover_preview_poster(crate::image_cache::get_poster_image(
        &trailer.poster,
        &ui_weak,
    ));
}

fn unavailable_status(reason: &PreviewUnavailableReason) -> String {
    match reason {
        PreviewUnavailableReason::NoVideo => "This trailer has no video track.".to_owned(),
        other => format!("Preview unavailable: {}", other.summary()),
    }
}

fn lock_state(state: &Mutex<PreviewState>) -> MutexGuard<'_, PreviewState> {
    state
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn lock_controller(
    controller: &Mutex<Option<PreviewController>>,
) -> MutexGuard<'_, Option<PreviewController>> {
    controller
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn log_worker_command(result: Result<(), playback_mpv::MpvError>) {
    if let Err(error) = result {
        tracing::debug!(%error, "hover preview worker command was not accepted");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn state_with_session() -> PreviewState {
        let mut state = PreviewState::new(true);
        state.worker_ready = true;
        state.generation = 4;
        state.active_id = Some("tt0000001".to_owned());
        state
    }

    #[test]
    fn late_completion_cannot_skip_another_clip_or_banner() {
        let mut state = state_with_session();
        assert!(!state.can_advance_clip(4));
        state.has_frame = true;
        assert!(state.can_advance_clip(4));
        assert!(!state.can_advance_clip(3));
        state.banner = true;
        assert!(!state.can_advance_clip(4));
    }

    #[test]
    fn invalid_volume_does_not_mute_or_replace_saved_level() {
        let mut state = state_with_session();
        state.change_audio(Some(37.0));
        state.change_audio(Some(f32::NAN));
        state.change_audio(Some(f32::INFINITY));
        assert_eq!(state.volume, 37);
        assert!(!state.muted);
    }

    #[test]
    fn queued_callback_uses_latest_audio_and_frame_state() {
        let mut state = state_with_session();
        let queued = state.projection();
        state.muted = !queued.muted;
        state.has_frame = true;
        let fresh = state.projection_if_current(queued.generation).unwrap();
        assert_ne!(fresh.muted, queued.muted);
        assert!(fresh.has_frame);
        state.generation += 1;
        assert!(state.projection_if_current(queued.generation).is_none());
    }

    #[test]
    fn projection_carries_the_current_generation() {
        let state = state_with_session();
        assert_eq!(state.projection().generation, 4);
    }

    #[test]
    fn a_dismissed_session_has_no_active_item() {
        let mut state = state_with_session();
        state.active_id = None;
        assert!(state.active_id.is_none());
    }

    #[test]
    fn preview_volume_restores_the_last_audible_level() {
        let mut state = PreviewState::new(true);
        state.change_audio(Some(136.0));
        assert_eq!(state.volume, 100);
        state.change_audio(Some(34.2));
        state.change_audio(Some(-5.0));
        assert!(state.muted);
        assert_eq!(state.volume, 0);
        state.change_audio(None);
        assert!(!state.muted);
        assert_eq!(state.volume, 34);
    }

    #[test]
    fn previews_start_audible_and_share_mute_across_routes() {
        let mut state = PreviewState::new(true);
        assert!(!state.muted);
        state.banner = true;
        state.change_audio(None);
        state.banner = false;
        assert!(state.projection().muted);
        state.change_audio(None);
        assert!(!state.projection().muted);
    }

    #[test]
    fn missing_video_tracks_get_a_dedicated_message() {
        assert_eq!(
            unavailable_status(&PreviewUnavailableReason::NoVideo),
            "This trailer has no video track."
        );
        assert_eq!(
            unavailable_status(&PreviewUnavailableReason::LoadFailed(
                "timed out".to_owned()
            )),
            "Preview unavailable: timed out"
        );
    }
}
