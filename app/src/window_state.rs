//! Windowed geometry is per device and independent of fullscreen and PiP.
use crate::MainWindow;
use slint::{
    ComponentHandle, Timer, TimerMode,
    winit_030::{EventResult, WinitWindowAccessor, winit},
};
use std::{fs, io::Write, path::Path, time::Duration};
use winit::{dpi::LogicalSize, window::Window};

pub fn write_file(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let temp = path.with_extension("json.new");
    let mut file = fs::File::create(&temp)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    drop(file);
    fs::rename(temp, path)
}

#[derive(Default, serde::Serialize, serde::Deserialize)]
struct Placement {
    width: u32,
    height: u32,
    maximized: bool,
}

fn path() -> std::path::PathBuf {
    crate::paths::get().root().join("window.json")
}

fn read() -> Placement {
    fs::read(path())
        .ok()
        .and_then(|data| serde_json::from_slice(&data).ok())
        .unwrap_or_default()
}

fn capture(window: &Window) {
    if window.fullscreen().is_some()
        || !window.is_resizable()
        || window.is_minimized() == Some(true)
    {
        return;
    }
    let mut data = read();
    data.maximized = window.is_maximized();
    if !data.maximized {
        let size = window.inner_size().to_logical::<u32>(window.scale_factor());
        if size.width < 800 || size.height < 450 {
            return;
        }
        data.width = size.width;
        data.height = size.height;
    }
    if let Ok(bytes) = serde_json::to_vec(&data)
        && let Err(error) = write_file(&path(), &bytes)
    {
        tracing::warn!(%error,"could not save window size");
    }
}

fn dimension(saved: u32, monitor: u32, minimum: u32) -> u32 {
    let default = (monitor as f64 * 0.86).round() as u32;
    let max = monitor.saturating_sub(64).max(minimum);
    if saved == 0 { default } else { saved }.clamp(minimum, max)
}

pub fn toggle(ui: &MainWindow) {
    let enter = !ui.window().is_fullscreen();
    if enter && !ui.get_player_pip_active() {
        ui.window().with_winit_window(capture);
    }
    ui.set_is_fullscreen(enter);
    ui.window().set_fullscreen(enter);
    if enter {
        return;
    }
    let saved = read();
    let weak = ui.as_weak();
    Timer::single_shot(Duration::from_millis(65), move || {
        let Some(ui) = weak.upgrade() else { return };
        if ui.get_is_fullscreen() || ui.get_player_pip_active() {
            return;
        }
        ui.window().with_winit_window(|window| {
            let Some(m) = window.current_monitor() else {
                return;
            };
            let scale = m.scale_factor();
            let screen = m.size().to_logical::<u32>(scale);
            let size = LogicalSize::new(
                dimension(saved.width, screen.width, 1000),
                dimension(saved.height, screen.height, 600),
            );
            window.set_maximized(false);
            let _ = window.request_inner_size(size);
            let mut pos = m.position();
            let outer = window.outer_size();
            pos.x += (m.size().width.saturating_sub(outer.width) / 2) as i32;
            pos.y += (m.size().height.saturating_sub(outer.height) / 2) as i32;
            window.set_outer_position(pos);
            if saved.maximized {
                window.set_maximized(true);
            }
        });
    });
}

pub fn install(ui: &MainWindow) {
    let weak = ui.as_weak();
    let timer = Timer::default();
    crate::window_hooks::register(ui, move |window, event| {
        if let Some(ui) = weak.upgrade()
            && !ui.get_is_fullscreen()
            && !ui.get_player_pip_active()
        {
            match event {
                winit::event::WindowEvent::Resized(_) => {
                    let weak = weak.clone();
                    timer.start(
                        TimerMode::SingleShot,
                        Duration::from_millis(280),
                        move || {
                            if let Some(ui) = weak.upgrade()
                                && !ui.get_is_fullscreen()
                                && !ui.get_player_pip_active()
                            {
                                ui.window().with_winit_window(capture);
                            }
                        },
                    );
                }
                winit::event::WindowEvent::CloseRequested => {
                    window.with_winit_window(capture);
                }
                _ => {}
            }
        }
        EventResult::Propagate
    });
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn initial_restore_and_monitor_changes() {
        assert_eq!(dimension(0, 1920, 1000), 1651);
        assert_eq!(dimension(1460, 1920, 1000), 1460);
        assert_eq!(dimension(3100, 1440, 1000), 1376);
        assert_eq!(dimension(200, 1280, 1000), 1000);
    }
}
