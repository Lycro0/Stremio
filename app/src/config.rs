use serde::{Deserialize, Serialize};
use std::sync::{OnceLock, RwLock};

static APP_CONFIG: OnceLock<RwLock<AppConfig>> = OnceLock::new();

/// How long the pointer must rest on a card before its trailer opens.
///
/// Shared with the migration below so the shipped default and the value an
/// existing profile is moved to cannot drift apart.
pub const DEFAULT_HOVER_PREVIEW_DELAY_MS: u32 = 1200;

/// The threshold this shipped with originally. It fires while the pointer is
/// still crossing a grid, so profiles still holding it are moved forward.
const LEGACY_HOVER_PREVIEW_DELAY_MS: u32 = 500;

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct AppConfig {
    pub config_version: u32,
    pub server_url: String,
    pub active_tab: i32,
    pub auto_launch_player: bool,
    pub torrent_port: u16,
    pub hardware_acceleration: bool,
    pub theme: ThemeConfig,
    pub tidb_api_key: String,
    pub tidb_show_intro: bool,
    pub tidb_show_recap: bool,
    pub tidb_show_credits: bool,
    pub tidb_show_preview: bool,
    pub shaders_enabled: bool,
    pub active_shader_preset: u8,
    #[serde(alias = "thumbfast_enabled")]
    pub thumbnail_previews_enabled: bool,
    pub cinema_metadata: bool,
    pub random_home: bool,
    pub personalize_home: bool,
    pub random_discover: bool,
    pub banner_trailers: bool,
    pub preview_muted: bool,
    pub rotate_home: bool,
    pub title_facts: bool,
    pub auto_skip_openings: bool,
    pub direct_trailers: bool,
    pub warm_trailers: bool,
    pub home_synopsis: bool,
    pub extra_ratings: bool,
    pub original_audio: bool,
    pub remember_player: bool,
    pub player_defaults: PlayerDefaults,
    pub hover_trailer_previews_enabled: bool,
    /// How long the pointer must rest on a card before its trailer opens.
    pub hover_trailer_preview_delay_ms: u32,
    pub onboarding_completed: bool,
    pub download_bandwidth_limit_bps: u64,
    pub region: String,
    pub home_row_order: Vec<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct PlayerDefaults {
    pub volume: Option<f32>,
    pub muted: Option<bool>,
    pub speed: Option<f32>,
    pub audio_delay: Option<i64>,
    pub subtitle_delay: Option<i64>,
    pub secondary_size: Option<f32>,
    pub secondary_offset: Option<f32>,
    pub secondary_language: Option<String>,
    pub video_scale: Option<u8>,
}

fn default_font_family() -> String {
    "Plus Jakarta Sans".to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct ThemeConfig {
    pub active_preset_idx: i32,
    #[serde(default = "default_font_family")]
    pub font_family: String,
    pub background: String,
    pub secondary_background: String,
    pub sidebar_background: String,
    pub modal_background: String,
    pub drawer_background: String,
    pub control_background: String,
    pub overlay: String,
    pub overlay_hover: String,
    pub overlay_pressed: String,
    pub divider: String,
    pub scrim: String,
    pub accent: String,
    pub accent_hover: String,
    pub success: String,
    pub warning: String,
    pub info: String,
    pub danger: String,
    pub focus: String,
    pub title_bar: String,
    pub card_background: String,
    pub card_border: String,
    pub text_primary: String,
    pub text_secondary: String,
    pub text_muted: String,
    pub skeleton_base: String,
    pub skeleton_shimmer: String,
    /// Palette the colour picker's "Saved" row offers, newest last.
    pub saved_colors: Vec<String>,
    pub saved_gradients: Vec<SavedGradientConfig>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SavedGradientConfig {
    pub angle: f32,
    pub start: String,
    pub end: String,
}

fn saved_gradient(angle: f32, start: &str, end: &str) -> SavedGradientConfig {
    SavedGradientConfig {
        angle,
        start: start.to_string(),
        end: end.to_string(),
    }
}

pub fn legacy_desktop_accent(accent: &str) -> bool {
    let lower = accent.to_ascii_lowercase();
    let rgb = if lower.len() == 9 {
        lower.strip_suffix("ff").unwrap_or(&lower)
    } else {
        &lower
    };
    matches!(
        rgb,
        "#a855f7" | "#7b5bf5" | "#3b82f6" | "#6366f1" | "#8b5cf6"
    )
}

impl Default for ThemeConfig {
    fn default() -> Self {
        Self {
            active_preset_idx: 0,
            font_family: "Plus Jakarta Sans".to_string(),
            background: "#000000".to_string(),
            secondary_background: "#000000".to_string(),
            sidebar_background: "#000000".to_string(),
            modal_background: "#1f1f1f".to_string(),
            drawer_background: "#00000066".to_string(),
            control_background: "#2d2d2d".to_string(),
            overlay: "#ffffff0d".to_string(),
            overlay_hover: "#ffffff14".to_string(),
            overlay_pressed: "#ffffff20".to_string(),
            divider: "#333333".to_string(),
            scrim: "#00000066".to_string(),
            accent: "#e50914".to_string(),
            accent_hover: "#b20710".to_string(),
            success: "#ffffff".to_string(),
            warning: "#e50914".to_string(),
            info: "#ffffff".to_string(),
            danger: "#dc2626".to_string(),
            focus: "#ffffff".to_string(),
            title_bar: "#000000".to_string(),
            card_background: "#1f1f1f".to_string(),
            card_border: "#333333".to_string(),
            text_primary: "#ffffff".to_string(),
            text_secondary: "#b3b3b3".to_string(),
            text_muted: "#ffffff80".to_string(),
            skeleton_base: "#232323".to_string(),
            skeleton_shimmer: "#333333".to_string(),
            saved_colors: [
                "#10b981", "#3b82f6", "#6366f1", "#8b5cf6", "#d946ef", "#f43f5e", "#ef4444",
                "#f97316", "#7b5bf5",
            ]
            .iter()
            .map(|hex| hex.to_string())
            .collect(),
            saved_gradients: vec![
                saved_gradient(135.0, "#7b5bf5", "#1a173e"),
                saved_gradient(135.0, "#3b82f6", "#1c2541"),
                saved_gradient(135.0, "#10b981", "#047857"),
                saved_gradient(135.0, "#f43f5e", "#881337"),
                saved_gradient(135.0, "#a855f7", "#121212"),
                saved_gradient(135.0, "#f97316", "#431407"),
            ],
        }
    }
}

impl Default for AppConfig {
    fn default() -> Self {
        Self {
            config_version: 6,
            server_url: "http://127.0.0.1:11470".to_string(),
            active_tab: 0,
            auto_launch_player: true,
            torrent_port: 11470,
            hardware_acceleration: true,
            theme: ThemeConfig::default(),
            tidb_api_key: String::new(),
            tidb_show_intro: true,
            tidb_show_recap: true,
            tidb_show_credits: true,
            tidb_show_preview: true,
            shaders_enabled: true,
            active_shader_preset: 0,
            thumbnail_previews_enabled: true,
            cinema_metadata: true,
            random_home: true,
            personalize_home: true,
            random_discover: true,
            banner_trailers: true,
            preview_muted: false,
            rotate_home: true,
            title_facts: true,
            auto_skip_openings: false,
            direct_trailers: true,
            warm_trailers: true,
            home_synopsis: true,
            extra_ratings: true,
            original_audio: true,
            remember_player: true,
            player_defaults: PlayerDefaults::default(),
            hover_trailer_previews_enabled: true,
            hover_trailer_preview_delay_ms: DEFAULT_HOVER_PREVIEW_DELAY_MS,
            onboarding_completed: false,
            download_bandwidth_limit_bps: 0,
            region: "US".to_owned(),
            home_row_order: Vec::new(),
        }
    }
}

impl AppConfig {
    fn migrate(&mut self) -> bool {
        let original_version = self.config_version;

        if self.config_version < 1 {
            // Version zero was generated with a palette that predates the
            // official stremio-web tokens. Only replace it when all legacy
            // values still match, preserving genuinely customized themes.
            let legacy_theme = self.theme.background.eq_ignore_ascii_case("#08070d")
                && self
                    .theme
                    .sidebar_background
                    .eq_ignore_ascii_case("#13111f")
                && self.theme.accent.eq_ignore_ascii_case("#7b5bf5")
                && self.theme.card_background.eq_ignore_ascii_case("#1a1829")
                && self.theme.card_border.eq_ignore_ascii_case("#2c2842")
                && self.theme.text_primary.eq_ignore_ascii_case("#ffffff")
                && self.theme.text_secondary.eq_ignore_ascii_case("#8d8a9f");

            if legacy_theme {
                self.theme = ThemeConfig::default();
            }
            self.config_version = 1;
        }
        if self.config_version < 2 {
            self.config_version = 2;
        }
        if self.config_version < 3 {
            // The delay is persisted, so raising the shipped default alone
            // leaves every existing profile on the old threshold. Only the
            // value this used to ship with is moved, which keeps a delay the
            // user picked deliberately.
            if self.hover_trailer_preview_delay_ms == LEGACY_HOVER_PREVIEW_DELAY_MS {
                self.hover_trailer_preview_delay_ms = DEFAULT_HOVER_PREVIEW_DELAY_MS;
            }
            self.config_version = 3;
        }
        if self.config_version < 4 {
            let theme = &mut self.theme;
            if theme.active_preset_idx == 0
                && theme.background.eq_ignore_ascii_case("#0c0b11")
                && theme.accent.eq_ignore_ascii_case("#7b5bf5")
                && theme.secondary_background.eq_ignore_ascii_case("#1a173e")
            {
                let mut oled = ThemeConfig::default();
                oled.font_family.clone_from(&theme.font_family);
                oled.saved_colors.clone_from(&theme.saved_colors);
                oled.saved_gradients.clone_from(&theme.saved_gradients);
                *theme = oled;
            }
            self.config_version = 4;
        }
        if self.config_version < 5 {
            let theme = &mut self.theme;
            // Keep custom presets, edited palettes, saved colours and fonts intact.
            if theme.active_preset_idx == 0
                && theme.background.eq_ignore_ascii_case("#000000")
                && theme.secondary_background.eq_ignore_ascii_case("#000000")
                && theme.modal_background.eq_ignore_ascii_case("#111111")
                && theme.control_background.eq_ignore_ascii_case("#ffffff0d")
                && theme.divider.eq_ignore_ascii_case("#ffffff14")
                && theme.accent.eq_ignore_ascii_case("#cf102b")
                && theme.accent_hover.eq_ignore_ascii_case("#ff4054")
                && theme.card_background.eq_ignore_ascii_case("#111111")
                && theme.card_border.eq_ignore_ascii_case("#303030")
                && theme.text_secondary.eq_ignore_ascii_case("#ffffffb3")
                && theme.skeleton_base.eq_ignore_ascii_case("#141414")
                && theme.skeleton_shimmer.eq_ignore_ascii_case("#242424")
            {
                let defaults = ThemeConfig::default();
                theme.background = defaults.background;
                theme.secondary_background = defaults.secondary_background;
                theme.modal_background = defaults.modal_background;
                theme.control_background = defaults.control_background;
                theme.divider = defaults.divider;
                theme.accent = defaults.accent;
                theme.accent_hover = defaults.accent_hover;
                theme.card_background = defaults.card_background;
                theme.card_border = defaults.card_border;
                theme.text_secondary = defaults.text_secondary;
                theme.skeleton_base = defaults.skeleton_base;
                theme.skeleton_shimmer = defaults.skeleton_shimmer;
            }
            self.config_version = 5;
        }
        if self.config_version < 6 {
            let theme = &mut self.theme;
            if legacy_desktop_accent(&theme.accent) {
                let mut oled = ThemeConfig::default();
                oled.font_family.clone_from(&theme.font_family);
                oled.saved_colors.clone_from(&theme.saved_colors);
                oled.saved_gradients.clone_from(&theme.saved_gradients);
                *theme = oled;
            } else if theme.accent.eq_ignore_ascii_case("#e50914") {
                theme.background = "#000000".into();
                theme.secondary_background = "#000000".into();
                theme.success = "#ffffff".into();
                theme.warning = "#e50914".into();
                theme.info = "#ffffff".into();
            }
            self.config_version = 6;
        }
        self.config_version != original_version
    }
}

fn restored_config(primary: Option<&str>, backup: Option<&str>) -> anyhow::Result<AppConfig> {
    if primary.is_none() && backup.is_none() {
        return Ok(AppConfig::default());
    }
    for raw in [primary, backup].into_iter().flatten() {
        if let Ok(value) = serde_json::from_str::<AppConfig>(raw) {
            return Ok(value);
        }
        tracing::warn!("could not read app preferences, trying previous snapshot");
    }
    anyhow::bail!("Could not read app preferences. Existing data was preserved for recovery.")
}

pub async fn init_config() -> anyhow::Result<()> {
    let primary = crate::db::get_setting("app_config").await?;
    let backup = crate::db::get_setting("app_config_previous").await?;
    let mut config = restored_config(primary.as_deref(), backup.as_deref())?;
    config.migrate();
    let _ = APP_CONFIG.set(RwLock::new(config));
    // Startup also migrates legacy keys to secure storage before the first write.
    Ok(())
}

pub fn load_config() -> AppConfig {
    if let Some(lock) = APP_CONFIG.get()
        && let Ok(guard) = lock.read()
    {
        return guard.clone();
    }
    AppConfig::default()
}

pub fn with_config<R>(read: impl FnOnce(&AppConfig) -> R) -> R {
    if let Some(lock) = APP_CONFIG.get()
        && let Ok(config) = lock.read()
    {
        return read(&config);
    }
    read(&AppConfig::default())
}

static WRITE_GATE: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
static DIRTY: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

pub fn edit(update: impl FnOnce(&mut AppConfig)) {
    let Some(lock) = APP_CONFIG.get() else { return };
    {
        let mut config = lock.write().unwrap_or_else(|e| e.into_inner());
        update(&mut config);
    }
    // Coalesce rapid slider updates. A queued job always reads the latest snapshot.
    if !DIRTY.swap(true, std::sync::atomic::Ordering::SeqCst) {
        tokio::spawn(async {
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
            if let Err(error) = flush().await {
                tracing::error!(%error,"failed to persist app preferences");
            }
        });
    }
}

pub fn save_config(config: &AppConfig) {
    edit(|target| *target = config.clone());
}

pub async fn save_config_async(config: &AppConfig) -> anyhow::Result<()> {
    save_config(config);
    flush().await
}

pub async fn flush() -> anyhow::Result<()> {
    let _guard = WRITE_GATE.lock().await;
    if APP_CONFIG.get().is_none() {
        return Ok(());
    }
    DIRTY.store(false, std::sync::atomic::Ordering::SeqCst);
    let mut current = load_config();
    current.tidb_api_key.clear();
    let serialized = serde_json::to_string(&current)?;
    let previous = crate::db::get_setting("app_config").await?;
    if let Some(mut old) = previous
        .as_deref()
        .and_then(|s| serde_json::from_str::<AppConfig>(s).ok())
    {
        old.tidb_api_key.clear();
        let backup = serde_json::to_string(&old)?;
        if serialized != backup {
            return crate::db::set_settings(&[
                ("app_config_previous", &backup),
                ("app_config", &serialized),
            ])
            .await;
        }
        if previous.as_deref() == Some(serialized.as_str()) {
            return Ok(());
        }
    }
    crate::db::set_setting("app_config", &serialized).await
}

pub fn parse_color(hex: &str) -> Option<slint::Color> {
    let hex = hex.trim_start_matches('#');
    // The channel slices below are byte offsets, even in imported themes.
    if !hex.is_ascii() {
        return None;
    }
    if hex.len() == 6 {
        let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
        let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
        let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
        Some(slint::Color::from_rgb_u8(r, g, b))
    } else if hex.len() == 8 {
        let r = u8::from_str_radix(&hex[0..2], 16).ok()?;
        let g = u8::from_str_radix(&hex[2..4], 16).ok()?;
        let b = u8::from_str_radix(&hex[4..6], 16).ok()?;
        let a = u8::from_str_radix(&hex[6..8], 16).ok()?;
        Some(slint::Color::from_argb_u8(a, r, g, b))
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn upgrades_and_recovery_keep_custom_preferences() {
        let old = r#"{"config_version":6,"hardware_acceleration":false,"hover_trailer_preview_delay_ms":810}"#;
        let mut saved = restored_config(Some(old), None).unwrap();
        assert!(saved.original_audio && saved.random_home);
        saved.player_defaults.speed = Some(1.25);
        saved.random_discover = false;
        let encoded = serde_json::to_string(&saved).unwrap();
        for primary in [Some(encoded.as_str()), Some("{"), None] {
            let cfg = restored_config(primary, Some(&encoded)).unwrap();
            assert!(!cfg.hardware_acceleration && !cfg.random_discover);
            assert_eq!(cfg.hover_trailer_preview_delay_ms, 810);
            assert_eq!(cfg.player_defaults.speed, Some(1.25));
        }
        assert!(restored_config(Some("{"), None).is_err());
    }

    #[test]
    fn invalid_color_channels_do_not_panic() {
        assert!(parse_color("#aé123").is_none());
        assert!(parse_color("#abf🚩0").is_none());
        assert!(parse_color("#E50914FF").is_some());
    }

    #[test]
    fn desktop_removes_saved_violet_from_config_and_profile() {
        for accent in ["#A855F7FF", "#7b5bf5", "#3B82F6ff"] {
            let mut config = AppConfig {
                config_version: 5,
                ..Default::default()
            };
            config.theme.accent = accent.into();
            assert!(config.migrate());
            assert_eq!(config.theme.accent, "#e50914");
            assert!(!config.migrate());
            let mut palette =
                crate::customization::default_theme(crate::customization::HomeLayoutPreset::TopBar)
                    .colors;
            palette.accent = accent.into();
            palette.normalize_desktop_palette();
            assert_eq!(palette.accent, "#e50914");
            assert_eq!(palette.background, "#000000");
        }
    }

    #[test]
    fn oled_migrates_stock_palette_once_and_preserves_swatches() {
        let mut config = AppConfig {
            config_version: 3,
            ..Default::default()
        };
        config.theme.background = "#0c0b11".into();
        config.theme.secondary_background = "#1a173e".into();
        config.theme.accent = "#7B5BF5".into();
        config.theme.saved_colors = vec!["#abcdef".into()];
        assert!(config.migrate());
        assert_eq!(config.theme.background, "#000000");
        assert_eq!(config.theme.accent, "#e50914");
        assert_eq!(config.theme.saved_colors, ["#abcdef"]);
        assert!(!config.migrate());
    }

    #[test]
    fn browse_palette_preserves_user_overrides() {
        for custom in [true, false] {
            let mut config = AppConfig {
                config_version: 4,
                ..Default::default()
            };
            config.theme.background = "#000000".into();
            config.theme.secondary_background = "#000000".into();
            config.theme.modal_background = "#111111".into();
            config.theme.control_background = "#ffffff0d".into();
            config.theme.divider = "#ffffff14".into();
            config.theme.accent = "#cf102b".into();
            config.theme.accent_hover = "#ff4054".into();
            config.theme.card_background = "#111111".into();
            config.theme.card_border = "#303030".into();
            config.theme.text_secondary = "#ffffffb3".into();
            config.theme.skeleton_base = "#141414".into();
            config.theme.skeleton_shimmer = "#242424".into();
            if custom {
                config.theme.accent = "#123456".into();
            }
            assert!(config.migrate());
            assert_eq!(
                config.theme.accent,
                if custom { "#123456" } else { "#e50914" }
            );
            assert_eq!(config.theme.background, "#000000");
            assert!(!config.migrate());
        }
    }

    fn legacy_config() -> AppConfig {
        let mut config = AppConfig {
            config_version: 0,
            ..Default::default()
        };
        config.theme.background = "#08070d".to_string();
        config.theme.sidebar_background = "#13111f".to_string();
        config.theme.accent = "#7B5BF5".to_string();
        config.theme.card_background = "#1a1829".to_string();
        config.theme.card_border = "#2c2842".to_string();
        config.theme.text_primary = "#ffffff".to_string();
        config.theme.text_secondary = "#8d8a9f".to_string();
        config
    }

    #[test]
    fn migrates_generated_legacy_theme_to_official_defaults() {
        let mut config = legacy_config();

        assert!(config.migrate());
        assert_eq!(config.config_version, 6);
        assert_eq!(config.theme.background, "#000000");
        assert_eq!(config.theme.secondary_background, "#000000");
        assert_eq!(config.theme.success, "#ffffff");
        assert_eq!(config.theme.warning, "#e50914");
        assert_eq!(config.theme.info, "#ffffff");
    }

    #[test]
    fn preserves_custom_theme_during_version_migration() {
        let mut config = legacy_config();
        config.theme.accent = "#ff3366".to_string();

        assert!(config.migrate());
        assert_eq!(config.config_version, 6);
        assert_eq!(config.theme.background, "#08070d");
        assert_eq!(config.theme.accent, "#ff3366");
    }

    #[test]
    fn migration_moves_the_shipped_hover_delay_forward() {
        // A stored value shadows the default, so without this the threshold
        // stays at 500ms however the default is edited.
        let mut config = AppConfig {
            config_version: 2,
            hover_trailer_preview_delay_ms: LEGACY_HOVER_PREVIEW_DELAY_MS,
            ..Default::default()
        };

        assert!(config.migrate());
        assert_eq!(config.config_version, 6);
        assert_eq!(
            config.hover_trailer_preview_delay_ms,
            DEFAULT_HOVER_PREVIEW_DELAY_MS
        );
    }

    #[test]
    fn migration_keeps_a_deliberately_chosen_hover_delay() {
        let mut config = AppConfig {
            config_version: 2,
            hover_trailer_preview_delay_ms: 250,
            ..Default::default()
        };

        assert!(config.migrate());
        assert_eq!(config.hover_trailer_preview_delay_ms, 250);
    }

    #[test]
    fn fills_new_semantic_theme_slots_when_reading_old_json() {
        let config: AppConfig = serde_json::from_str(
            r##"{
                "server_url": "http://127.0.0.1:11470",
                "theme": {
                    "background": "#111111",
                    "accent": "#abcdef"
                }
            }"##,
        )
        .expect("old config should deserialize with semantic defaults");

        assert_eq!(config.theme.background, "#111111");
        assert_eq!(config.theme.accent, "#abcdef");
        assert_eq!(config.theme.drawer_background, "#00000066");
        assert_eq!(config.theme.text_muted, "#ffffff80");
    }

    #[test]
    fn old_thumbfast_setting_deserializes_under_the_new_name() {
        let config: AppConfig = serde_json::from_str(r#"{"thumbfast_enabled":false}"#)
            .expect("legacy thumbnail setting should deserialize");
        assert!(!config.thumbnail_previews_enabled);
    }

    #[test]
    fn thumbnail_setting_serializes_only_the_new_name() {
        let serialized = serde_json::to_string(&AppConfig::default()).expect("serialize config");
        assert!(serialized.contains("thumbnail_previews_enabled"));
        assert!(!serialized.contains("thumbfast_enabled"));
    }
}
