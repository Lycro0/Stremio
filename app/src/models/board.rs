use crate::models::details::{load_meta_details_for_video, open_details_route};
use crate::models::{
    CatalogScope, Fingerprint, SyncFingerprint, catalog_name_index, fingerprint_catalog_projection,
    library_details_video_id, project_catalog_section, queue_visible_catalog,
    spawn_catalog_visibility_loader, sync_fingerprint_changed,
};
use crate::{AppModel, MainWindow, NavigationController};
use crate::{BoardSection, MediaCardItem};
use core_env::DesktopEnv;
use slint::{ComponentHandle, Model};
use std::hash::{BuildHasher, RandomState};
use std::sync::{Arc, Mutex, OnceLock};

/// Stable until restart so repainting or a late poster never reshuffles a shelf.
pub(super) fn shuffled_rank(id: &str) -> u64 {
    static SEED: OnceLock<RandomState> = OnceLock::new();
    SEED.get_or_init(RandomState::new).hash_one(id)
}

fn fresh_sections(
    rows: &[BoardSection],
    excluded: &std::collections::HashSet<String>,
    personalize: bool,
) -> (Vec<BoardSection>, Vec<MediaCardItem>) {
    let mut picks = std::collections::HashMap::new();
    let mut fresh = Vec::new();
    for row in rows.iter().filter(|row| !row.is_continue_watching) {
        let label = row.title.to_lowercase();
        if [
            "recently played",
            "because you watched",
            "your library",
            "continue watching",
            "watch history",
            "my list",
        ]
        .iter()
        .any(|term| label.contains(term))
        {
            continue;
        }
        let mut cards = row
            .items
            .iter()
            .filter(|c| !c.id.is_empty() && !excluded.contains(c.id.as_str()))
            .collect::<Vec<_>>();
        cards.sort_by_cached_key(|c| shuffled_rank(c.id.as_str()));
        let hits = if personalize {
            row.items
                .iter()
                .filter(|card| excluded.contains(card.id.as_str()))
                .map(|card| card.id.to_string())
                .collect::<std::collections::HashSet<_>>()
                .len()
        } else {
            0
        };
        // A catalogue gets one to three picks each round. Overlap increases
        // frequency without drowning out smaller or newly installed lists.
        let weight = 1 + hits.min(2);
        for (i, card) in cards
            .iter()
            .filter(|c| matches!(c.media_type.as_str(), "series" | "movie" | "anime"))
            .enumerate()
        {
            let key = (i / weight, shuffled_rank(card.id.as_str()));
            let pick = picks
                .entry((card.media_type.to_string(), card.id.to_string()))
                .or_insert((key, card.clone()));
            if key < pick.0 {
                *pick = (key, card.clone());
            }
        }
        if !cards.is_empty() || row.loading || row.items.row_count() == 0 {
            let mut fresh_row = row.clone();
            fresh_row.items = slint::ModelRc::new(slint::VecModel::from(cards));
            fresh.push(fresh_row);
        }
    }
    let mut pool: Vec<_> = picks.into_values().collect();
    pool.sort_by_key(|(key, _)| *key);
    (fresh, pool.into_iter().map(|(_, card)| card).collect())
}

static SECTION_FINGERPRINTS: OnceLock<Mutex<Vec<SyncFingerprint>>> = OnceLock::new();
use stremio_core::{
    models::{
        catalogs_with_extra::CatalogsWithExtra, continue_watching_preview::ContinueWatchingPreview,
    },
    runtime::{
        Runtime, RuntimeAction,
        msg::{Action, ActionCtx, ActionLoad},
    },
    types::addon::Descriptor,
    types::streams::StreamsItemKey,
};
use url::Url;

static LAST_SYNC_STATE: OnceLock<Mutex<Option<SyncFingerprint>>> = OnceLock::new();

/// Only infer episode coordinates from an exact, unambiguous series identifier.
/// Providers with opaque, absolute or date-based IDs keep their original labels.
pub(super) fn watch_context(
    kind: &str,
    id: &str,
    video: Option<&str>,
    offset: u64,
    duration: u64,
) -> String {
    let mut parts = Vec::with_capacity(2);
    if kind == "series"
        && let Some(suffix) = video
            .and_then(|v| v.strip_prefix(id))
            .and_then(|v| v.strip_prefix(':'))
        && let Some((season, episode)) = suffix.split_once(':')
        && let (Ok(season), Ok(episode)) = (season.parse::<u16>(), episode.parse::<u32>())
        && episode > 0
    {
        parts.push(format!("S{season} E{episode}"));
    }
    if offset > 0 && duration > offset {
        parts.push(format!("{} min left", (duration - offset).div_ceil(60_000)));
    }
    if parts.is_empty() {
        kind.to_owned()
    } else {
        parts.join("  ·  ")
    }
}

fn find_preview<'a>(
    board: &'a CatalogsWithExtra,
    id: &str,
    kind: &str,
) -> Option<&'a stremio_core::types::resource::MetaItemPreview> {
    board
        .catalogs
        .iter()
        .flatten()
        .filter_map(|page| {
            page.content
                .as_ref()
                .and_then(stremio_core::models::common::Loadable::ready)
        })
        .flatten()
        .find(|meta| meta.id == id && meta.r#type == kind)
}

fn project_spotlight(
    ui: &MainWindow,
    board: &CatalogsWithExtra,
    card: Option<&MediaCardItem>,
    in_library: bool,
) {
    use crate::image_cache::{ArtworkSlot, slot_image};
    let meta = card.and_then(|card| find_preview(board, &card.id, &card.media_type));
    ui.set_spotlight_can_save(meta.is_some() && !in_library);
    if let Some(card) = card {
        if ui.get_feature_id().as_str() == format!("{}/{}", card.media_type, card.id) {
            if let Some(meta) = meta {
                if ui.get_spotlight_key().is_empty() {
                    let (key, image) = slot_image(meta.background.as_ref(), ArtworkSlot::Backdrop);
                    ui.set_spotlight_key(key);
                    ui.set_spotlight_image(image);
                }
                if ui.get_spotlight_logo_key().is_empty() {
                    let (key, image) = slot_image(meta.logo.as_ref(), ArtworkSlot::Logo);
                    ui.set_spotlight_logo_key(key);
                    ui.set_spotlight_logo(image);
                }
                if ui.get_spotlight_synopsis().is_empty() {
                    let text = meta.description.as_deref().unwrap_or_default();
                    ui.set_spotlight_synopsis(text.chars().take(420).collect::<String>().into());
                }
            }
            return;
        }
        crate::cinema::spotlight(ui, &card.media_type, &card.id);
        let year = meta.map(crate::playback::preview_year).unwrap_or_default();
        crate::ratings::billboard(
            ui,
            card.title.to_string(),
            year,
            card.media_type.as_str() == "series",
            card.id.starts_with("kitsu:"),
        );
        if ui.get_warm_trailers() && ui.get_direct_trailers() && ui.get_banner_trailers() {
            let pool = ui.get_spotlight_pool();
            if pool.row_count() > 1
                && let Some(next) =
                    pool.row_data((ui.get_spotlight_index() as usize + 1) % pool.row_count())
                && let Some(info) = find_preview(board, &next.id, &next.media_type)
            {
                let title = next.title.to_string();
                let year = crate::playback::preview_year(info);
                let series = next.media_type.as_str() == "series";
                tokio::spawn(async move {
                    if let Some(master) = media_integrations::reviews::lookup(&title, &year, series)
                        .await
                        .trailer
                    {
                        media_integrations::reviews::preview_stream(master).await;
                    }
                });
            }
        }
    } else {
        ui.set_feature_id(Default::default());
        ui.set_spotlight_score(Default::default());
        ui.set_spotlight_genres(Default::default());
    }
    let (key, image) = slot_image(
        meta.and_then(|m| m.background.as_ref()),
        ArtworkSlot::Backdrop,
    );
    ui.set_spotlight_key(key);
    ui.set_spotlight_image(image);
    let (logo_key, logo) = slot_image(meta.and_then(|m| m.logo.as_ref()), ArtworkSlot::Logo);
    ui.set_spotlight_logo_key(logo_key);
    ui.set_spotlight_logo(logo);
    let mut facts = Vec::new();
    if let Some(meta) = meta {
        facts.extend(
            [meta.release_info.as_deref(), meta.runtime.as_deref()]
                .into_iter()
                .flatten()
                .filter(|s| !s.trim().is_empty()),
        );
        facts.extend(
            meta.links
                .iter()
                .filter(|l| {
                    l.category.eq_ignore_ascii_case("genre")
                        || l.category.eq_ignore_ascii_case("genres")
                })
                .map(|l| l.name.as_str())
                .filter(|s| !s.trim().is_empty())
                .take(3),
        );
    }
    ui.set_spotlight_facts(facts.join("  ·  ").into());
    let synopsis = meta
        .and_then(|m| m.description.as_deref())
        .unwrap_or_default();
    ui.set_spotlight_synopsis(synopsis.chars().take(420).collect::<String>().into());
}

pub fn reset(ui: &MainWindow) {
    crate::models::clear_sync_fingerprint(&LAST_SYNC_STATE);
    ui.set_board_sections(Default::default());
    ui.set_spotlight_pool(Default::default());
    ui.set_discover_sections(Default::default());
    ui.set_board_continue_watching(Default::default());
    ui.set_board_scroll_y(0.0);
    ui.set_browse_scroll_y(0.0);
    crate::cinema::cancel_spotlight();
    ui.set_feature_id(Default::default());
    ui.set_spotlight_index(0);
    ui.set_spotlight_row(0);
    ui.set_spotlight_image(Default::default());
    ui.set_spotlight_key(Default::default());
    ui.set_spotlight_logo(Default::default());
    ui.set_spotlight_logo_key(Default::default());
    ui.set_spotlight_facts(Default::default());
    ui.set_spotlight_synopsis(Default::default());
    ui.set_spotlight_can_save(false);
}

pub fn setup(
    ui: &MainWindow,
    runtime: &Arc<Runtime<DesktopEnv, AppModel>>,
    navigation: &NavigationController,
) {
    let ui_weak = ui.as_weak();
    let catalog_loader = spawn_catalog_visibility_loader(runtime, CatalogScope::Board);

    ui.on_board_catalog_visible(move |index| {
        queue_visible_catalog(&catalog_loader, index);
    });

    ui.on_option_changed({
        let weak = ui.as_weak();
        let runtime = runtime.clone();
        move |name, value| {
            let Some(ui) = weak.upgrade() else { return };
            match name.as_str() {
                "personalize_home" => {
                    crate::config::edit(|cfg| cfg.personalize_home = value);
                    ui.set_personalize_home(value);
                }
                "random_home" => {
                    crate::config::edit(|cfg| cfg.random_home = value);
                    ui.set_random_home(value);
                }
                "random_discover" => {
                    crate::config::edit(|cfg| cfg.random_discover = value);
                    ui.set_random_discover(value);
                }
                "rotate_home" => {
                    crate::config::edit(|cfg| cfg.rotate_home = value);
                    ui.set_rotate_home(value);
                }
                "banner_trailers" => {
                    crate::config::edit(|cfg| cfg.banner_trailers = value);
                    ui.set_banner_trailers(value);
                }
                "title_facts" => {
                    crate::config::edit(|cfg| cfg.title_facts = value);
                    ui.set_title_facts(value);
                }
                "remember_player" => {
                    crate::config::edit(|cfg| cfg.remember_player = value);
                    ui.set_remember_player(value);
                }
                "auto_skip_openings" => {
                    crate::config::edit(|cfg| cfg.auto_skip_openings = value);
                    ui.set_auto_skip_openings(value);
                }
                "direct_trailers" => {
                    crate::config::edit(|cfg| cfg.direct_trailers = value);
                    ui.set_direct_trailers(value);
                }
                "warm_trailers" => {
                    crate::config::edit(|cfg| cfg.warm_trailers = value);
                    ui.set_warm_trailers(value);
                }
                "home_synopsis" => {
                    crate::config::edit(|cfg| cfg.home_synopsis = value);
                    ui.set_home_synopsis(value);
                }
                "extra_ratings" => {
                    crate::config::edit(|cfg| cfg.extra_ratings = value);
                    ui.set_extra_ratings(value);
                }
                "original_audio" => {
                    crate::config::edit(|cfg| cfg.original_audio = value);
                    ui.set_original_audio(value);
                }
                _ => return,
            }
            if matches!(
                name.as_str(),
                "random_home" | "random_discover" | "personalize_home"
            ) {
                if let Some((cw, board, addons)) = runtime.model().ok().map(|m| {
                    (
                        m.continue_watching_preview.clone(),
                        m.board.clone(),
                        m.ctx.profile.addons.clone(),
                    )
                }) {
                    sync(&ui, &cw, &board, &addons, &weak, &runtime);
                }
            }
        }
    });

    ui.on_next_spotlight_source({
        let weak = ui.as_weak();
        move || {
            let Some(ui) = weak.upgrade() else { return };
            if ui.get_random_home() {
                let pool = ui.get_spotlight_pool();
                if pool.row_count() > 1 {
                    let current = ui.get_spotlight_index() as usize;
                    let next =
                        (current + rand::random_range(1..pool.row_count())) % pool.row_count();
                    ui.invoke_spotlight_changed(next as i32);
                }
                return;
            }
            let rows = ui.get_board_sections();
            let count = rows.row_count();
            let current = ui.get_spotlight_row() as usize;
            for offset in 1..count {
                let next = (current + offset) % count;
                if rows
                    .row_data(next)
                    .is_some_and(|row| row.items.row_count() > 0)
                {
                    ui.set_spotlight_row(next as i32);
                    ui.invoke_spotlight_changed(0);
                    break;
                }
            }
        }
    });

    ui.on_spotlight_changed({
        let runtime = runtime.clone();
        let ui_weak = ui_weak.clone();
        move |index| {
            let Some(ui) = ui_weak.upgrade() else { return };
            let items = if ui.get_random_home() {
                ui.get_spotlight_pool()
            } else {
                let Some(row) = ui
                    .get_board_sections()
                    .row_data(ui.get_spotlight_row() as usize)
                else {
                    return;
                };
                row.items
            };
            let Some(card) = items.row_data(index as usize) else {
                return;
            };
            let Ok(model) = runtime.model() else { return };
            let saved = model
                .ctx
                .library
                .items
                .get(card.id.as_str())
                .is_some_and(|it| !it.removed);
            ui.set_spotlight_index(index);
            project_spotlight(&ui, &model.board, Some(&card), saved);
        }
    });

    ui.on_spotlight_save({
        let runtime = runtime.clone();
        let ui_weak = ui_weak.clone();
        move |id, kind| {
            let preview = runtime
                .model()
                .ok()
                .and_then(|model| find_preview(&model.board, &id, &kind).cloned());
            if let Some(preview) = preview {
                runtime.dispatch(RuntimeAction {
                    field: None,
                    action: Action::Ctx(ActionCtx::AddToLibrary(preview)),
                });
                if let Some(ui) = ui_weak.upgrade() {
                    ui.set_spotlight_can_save(false);
                }
            }
        }
    });

    ui.on_board_item_selected({
        let runtime = runtime.clone();
        let ui_weak = ui_weak.clone();
        let navigation = navigation.clone();
        move |id, media_type, video_id| {
            let id = id.to_string();
            if let Some(ui) = ui_weak.upgrade() {
                open_details_route(&ui, &runtime, &navigation, &id);
            }
            let media_type = media_type.to_string();
            let video_id = (!video_id.is_empty()).then(|| video_id.to_string());
            load_meta_details_for_video(&runtime, id, Some(media_type), video_id);
        }
    });

    ui.on_remove_continue_watching({
        let runtime = runtime.clone();
        move |id| {
            let rt = runtime.clone();
            let id = id.to_string();
            tokio::spawn(async move {
                rt.dispatch(RuntimeAction {
                    field: None,
                    action: Action::Ctx(ActionCtx::RewindLibraryItem(id.clone())),
                });
                rt.dispatch(RuntimeAction {
                    field: None,
                    action: Action::Ctx(ActionCtx::DismissNotificationItem(id)),
                });
            });
        }
    });

    ui.on_board_see_all_continue_watching({
        let ui_weak = ui_weak.clone();
        move || {
            if let Some(ui) = ui_weak.upgrade() {
                ui.invoke_tab_changed(2);
            }
        }
    });

    ui.on_board_see_all_clicked({
        let runtime = runtime.clone();
        let ui_weak = ui_weak.clone();
        move |catalog_index| {
            let Ok(catalog_index) = usize::try_from(catalog_index) else {
                return;
            };
            let request = runtime.model().ok().and_then(|model| {
                model
                    .board
                    .catalogs
                    .get(catalog_index)
                    .and_then(|catalog| catalog.first())
                    .map(|page| page.request.clone())
            });
            let Some(request) = request else {
                tracing::warn!(catalog_index, "cannot navigate to a missing Board catalog");
                return;
            };
            runtime.dispatch(RuntimeAction {
                field: None,
                action: Action::Load(ActionLoad::CatalogWithFilters(Some(
                    stremio_core::models::catalog_with_filters::Selected { request },
                ))),
            });
            if let Some(ui) = ui_weak.upgrade() {
                ui.invoke_tab_changed(1);
            }
        }
    });

    ui.on_board_play_clicked({
        let runtime = runtime.clone();
        let ui_weak = ui_weak.clone();
        let navigation = navigation.clone();
        move |id| {
            let id = id.to_string();
            // Extract needed data while holding the model read lock, then drop
            // the lock before dispatching (which acquires a write lock).
            let play_info = runtime.model().ok().and_then(|model| {
                model
                    .continue_watching_preview
                    .items
                    .iter()
                    .find(|i| i.library_item.id == id)
                    .map(|item| {
                        let video_id = library_details_video_id(
                            item.library_item.state.video_id.as_deref(),
                            item.library_item.state.time_offset,
                            item.library_item.behavior_hints.default_video_id.as_deref(),
                            false,
                        );
                        let saved_stream = item
                            .library_item
                            .state
                            .video_id
                            .as_ref()
                            .and_then(|video_id| {
                                model.ctx.streams.items.get(&StreamsItemKey {
                                    meta_id: item.library_item.id.clone(),
                                    video_id: video_id.clone(),
                                })
                            })
                            .cloned();
                        (
                            item.library_item.r#type.clone(),
                            video_id.map(String::from),
                            saved_stream,
                        )
                    })
            });
            // Read lock is now dropped — safe to dispatch and navigate.
            if let Some((_media_type, _video_id, Some(saved_stream))) = play_info.as_ref() {
                if let Some(ui) = ui_weak.upgrade() {
                    crate::deep_link::open_saved_stream(
                        &ui,
                        &runtime,
                        &navigation,
                        saved_stream.clone(),
                    );
                }
                return;
            }
            if let Some((media_type, video_id, _saved_stream)) = play_info {
                load_meta_details_for_video(&runtime, id.clone(), Some(media_type), video_id);
            }
            if let Some(ui) = ui_weak.upgrade() {
                open_details_route(&ui, &runtime, &navigation, &id);
            }
        }
    });

    ui.on_board_dismiss_server_warning({
        let ui_weak = ui_weak.clone();
        move || {
            if let Err(error) = open::that("https://www.stremio.com/download-service") {
                tracing::warn!(%error, "could not open the streaming-service download page");
            }
            if let Some(ui) = ui_weak.upgrade() {
                ui.set_board_show_server_warning(false);
            }
        }
    });

    ui.on_board_reload_server({
        let runtime = runtime.clone();
        let ui_weak = ui_weak.clone();
        move || {
            let dismissed_until = chrono::Utc::now()
                .checked_add_months(chrono::Months::new(1))
                .unwrap_or_else(chrono::Utc::now);
            crate::models::settings::update_profile_settings(&runtime, |settings| {
                settings.streaming_server_warning_dismissed = Some(dismissed_until);
            });
            if let Some(ui) = ui_weak.upgrade() {
                ui.set_board_show_server_warning(false);
            }
        }
    });

    ui.on_board_open_server_settings({
        let runtime = runtime.clone();
        let ui_weak = ui_weak.clone();
        move || {
            let dismissed_until = chrono::Utc::now()
                .checked_add_months(chrono::Months::new(600))
                .unwrap_or_else(chrono::Utc::now);
            crate::models::settings::update_profile_settings(&runtime, |settings| {
                settings.streaming_server_warning_dismissed = Some(dismissed_until);
            });
            if let Some(ui) = ui_weak.upgrade() {
                ui.set_board_show_server_warning(false);
            }
        }
    });
}

#[tracing::instrument(skip_all)]
#[cfg_attr(feature = "profiling", hotpath::measure)]
pub fn sync(
    ui: &MainWindow,
    continue_watching: &ContinueWatchingPreview,
    board: &CatalogsWithExtra,
    addons: &[Descriptor],
    _ui_weak: &slint::Weak<MainWindow>,
    runtime: &Arc<Runtime<DesktopEnv, AppModel>>,
) {
    if let Ok(model) = runtime.model() {
        let show_warning = model
            .ctx
            .profile
            .settings
            .streaming_server_warning_dismissed
            .is_none_or(|dismissed_until| dismissed_until < chrono::Utc::now())
            && matches!(
                &model.streaming_server.settings,
                stremio_core::models::common::Loadable::Err(_)
            );
        ui.set_board_show_server_warning(show_warning);
    }

    let mut fingerprint = Fingerprint::new();
    fingerprint.bool(ui.get_random_home());
    fingerprint.bool(ui.get_personalize_home());
    fingerprint.bool(ui.get_random_discover());
    let mut excluded = runtime
        .model()
        .ok()
        .map(|m| {
            m.ctx
                .library
                .items
                .values()
                .filter(|it| !it.removed || it.state.time_offset > 0 || it.state.times_watched > 0)
                .map(|it| it.id.clone())
                .collect::<std::collections::HashSet<_>>()
        })
        .unwrap_or_default();
    excluded.extend(
        continue_watching
            .items
            .iter()
            .map(|item| item.library_item.id.clone()),
    );
    fingerprint.usize(excluded.len());
    fingerprint.u64(excluded.iter().fold(0, |a, id| a ^ shuffled_rank(id)));
    for item in &continue_watching.items {
        let library_item = &item.library_item;
        fingerprint.str(&library_item.id);
        fingerprint.str(&library_item.r#type);
        fingerprint.optional_str(library_item.state.video_id.as_deref());
        fingerprint.optional_str(library_item.behavior_hints.default_video_id.as_deref());
        fingerprint.str(&library_item.name);
        fingerprint.optional_str(library_item.poster.as_ref().map(Url::as_str));
        fingerprint.u64(library_item.state.time_offset);
        fingerprint.u64(library_item.state.duration);
        fingerprint.usize(item.notifications);
    }
    for addon in addons {
        fingerprint.str(addon.transport_url.as_str());
        for catalog in &addon.manifest.catalogs {
            fingerprint.str(&catalog.id);
            fingerprint.str(&catalog.r#type);
            fingerprint.optional_str(catalog.name.as_deref());
        }
    }
    fingerprint_catalog_projection(&mut fingerprint, board);
    if !sync_fingerprint_changed(&LAST_SYNC_STATE, fingerprint.finish()) {
        return;
    }

    // 1. Sync Continue Watching
    let continue_watching_items: Vec<MediaCardItem> = {
        let _span = tracing::info_span!("sync_continue_watching").entered();
        let saved_stream_keys = runtime
            .model()
            .ok()
            .map(|model| {
                model
                    .ctx
                    .streams
                    .items
                    .keys()
                    .cloned()
                    .collect::<std::collections::HashSet<_>>()
            })
            .unwrap_or_default();
        let mut items = Vec::with_capacity(continue_watching.items.len());
        for item in &continue_watching.items {
            let library_item = &item.library_item;
            // Older library entries can have no artwork. Reuse an already
            // loaded catalog poster only when both identity and type match.
            let poster = library_item.poster.as_ref().or_else(|| {
                board
                    .catalogs
                    .iter()
                    .flatten()
                    .filter_map(|page| {
                        page.content
                            .as_ref()
                            .and_then(stremio_core::models::common::Loadable::ready)
                    })
                    .flatten()
                    .filter(|meta| {
                        meta.id.as_str() == library_item.id.as_str()
                            && meta.r#type.as_str() == library_item.r#type.as_str()
                    })
                    .find_map(|meta| meta.poster.as_ref())
            });
            let poster_url = poster.map(Url::as_str).unwrap_or_default();
            let prog = library_item.progress();
            items.push(MediaCardItem {
                id: library_item.id.as_str().into(),
                media_type: library_item.r#type.as_str().into(),
                video_id: library_details_video_id(
                    library_item.state.video_id.as_deref(),
                    library_item.state.time_offset,
                    library_item.behavior_hints.default_video_id.as_deref(),
                    false,
                )
                .unwrap_or_default()
                .into(),
                title: library_item.name.as_str().into(),
                poster_url: poster_url.into(),
                poster: crate::image_cache::get_cached_image_url(poster_url),
                description: watch_context(
                    &library_item.r#type,
                    &library_item.id,
                    library_item.state.video_id.as_deref(),
                    library_item.state.time_offset,
                    library_item.state.duration,
                )
                .into(),
                show_checkmark: false,
                show_progress: prog > 0.0,
                progress_value: (prog / 100.0).clamp(0.0, 1.0) as f32,
                new_videos: i32::try_from(item.notifications.min(99)).unwrap_or(99),
                can_play: library_item
                    .state
                    .video_id
                    .as_ref()
                    .is_some_and(|video_id| {
                        saved_stream_keys.contains(&StreamsItemKey {
                            meta_id: library_item.id.clone(),
                            video_id: video_id.clone(),
                        })
                    }),
            });
        }
        items
    };
    let has_continue_watching = !continue_watching_items.is_empty();
    let continue_watching_model =
        slint::ModelRc::new(slint::VecModel::from(continue_watching_items));
    ui.set_board_continue_watching(continue_watching_model.clone());

    // 2. Sync Board Sections
    let board_sections = {
        let _span = tracing::info_span!("sync_board_sections").entered();
        let catalog_names = catalog_name_index(addons);
        let mut board_sections =
            Vec::with_capacity(board.catalogs.len() + if has_continue_watching { 1 } else { 0 });
        if has_continue_watching {
            board_sections.push(BoardSection {
                title: "Continue watching".into(),
                r_type: "".into(),
                catalog_id: "".into(),
                addon_base: "".into(),
                catalog_index: -1,
                loading: false,
                error_message: "".into(),
                items: continue_watching_model,
                is_continue_watching: true,
                poster_shape: "poster".into(),
            });
        }
        for (catalog_index, catalog) in board.catalogs.iter().enumerate() {
            let Some(page) = catalog.first() else {
                continue;
            };
            let catalog_name = catalog_names
                .get(&(
                    page.request.base.as_str(),
                    page.request.path.id.as_str(),
                    page.request.path.r#type.as_str(),
                ))
                .copied()
                .unwrap_or(page.request.path.id.as_str());
            if let Some(section) = project_catalog_section(catalog_index, catalog, catalog_name) {
                board_sections.push(section);
            }
        }
        board_sections
    };

    // Reuse the active title while providers complete. Keep the billboard
    // in the first virtual row even when that provider is pending or failed.
    let existing = ui.get_board_sections();
    let previous = existing
        .row_data(ui.get_spotlight_row() as usize)
        .and_then(|row| row.items.row_data(ui.get_spotlight_index() as usize));
    let row_index = existing
        .row_data(ui.get_spotlight_row() as usize)
        .and_then(|old| {
            board_sections.iter().position(|row| {
                row.addon_base == old.addon_base
                    && row.catalog_id == old.catalog_id
                    && row.r_type == old.r_type
                    && row.is_continue_watching == old.is_continue_watching
                    && row.items.row_count() > 0
            })
        })
        .or_else(|| {
            board_sections
                .iter()
                .position(|row| row.items.row_count() > 0)
        })
        .unwrap_or(0);
    let row = board_sections.get(row_index);
    let index = previous
        .as_ref()
        .and_then(|previous| {
            row?.items
                .iter()
                .position(|card| card.id == previous.id && card.media_type == previous.media_type)
        })
        .unwrap_or(0);
    let (fresh, mut pool) = fresh_sections(&board_sections, &excluded, ui.get_personalize_home());
    let (index, lead) = if ui.get_random_home() {
        // Preserve the current selection and already viewed prefix as later
        // catalogues arrive. Insert newly ranked choices into the tail only.
        let old = ui.get_spotlight_pool();
        let selected = ui.get_spotlight_index() as usize;
        let mut index = 0;
        if let Some(active) = old.row_data(selected) {
            let previous: std::collections::HashMap<_, _> = old
                .iter()
                .take(selected + 1)
                .enumerate()
                .map(|(i, c)| ((c.media_type.to_string(), c.id.to_string()), i))
                .collect();
            pool.sort_by_cached_key(|c| {
                previous
                    .get(&(c.media_type.to_string(), c.id.to_string()))
                    .copied()
                    .unwrap_or(usize::MAX)
            });
            if let Some(i) = pool
                .iter()
                .position(|c| c.id == active.id && c.media_type == active.media_type)
            {
                index = i;
            } else if excluded.contains(active.id.as_str())
                && find_preview(board, &active.id, &active.media_type).is_some()
            {
                // Saving a featured title should not cut off its preview.
                index = selected.min(pool.len());
                pool.insert(index, active);
            }
        }
        (index, pool.get(index).cloned())
    } else {
        (index, row.and_then(|row| row.items.row_data(index)))
    };
    ui.set_spotlight_pool(slint::ModelRc::new(slint::VecModel::from(pool)));
    ui.set_discover_sections(slint::ModelRc::new(slint::VecModel::from(fresh)));
    let saved = lead.as_ref().is_some_and(|card| {
        runtime.model().ok().is_some_and(|model| {
            model
                .ctx
                .library
                .items
                .get(card.id.as_str())
                .is_some_and(|item| !item.removed)
        })
    });
    ui.set_spotlight_row(row_index as i32);
    ui.set_spotlight_index(index as i32);
    project_spotlight(ui, board, lead.as_ref(), saved);

    // Keep the same model through lazy loads. Slint can adjust its first
    // visible row on insert/remove, but replacing the model resets the viewport.
    let mut cache = SECTION_FINGERPRINTS
        .get_or_init(|| Mutex::new(Vec::new()))
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    if let Some(model) = existing
        .as_any()
        .downcast_ref::<slint::VecModel<BoardSection>>()
    {
        reconcile_sections(model, &mut cache, board_sections);
    } else {
        *cache = board_sections
            .iter()
            .map(section_data_fingerprint)
            .collect();
        ui.set_board_sections(slint::ModelRc::new(slint::VecModel::from(board_sections)));
    }
}

// Catalogs are projected in ascending order with Continue Watching at -1.
// A pending catalog can disappear when its provider reports empty content.
pub(super) fn reconcile_sections(
    model: &slint::VecModel<BoardSection>,
    cache: &mut Vec<SyncFingerprint>,
    sections: Vec<BoardSection>,
) {
    if cache.len() != model.row_count() {
        *cache = model
            .iter()
            .map(|row| section_data_fingerprint(&row))
            .collect();
    }
    let total = sections.len();
    for (i, section) in sections.into_iter().enumerate() {
        while model
            .row_data(i)
            .is_some_and(|old| old.catalog_index < section.catalog_index)
        {
            model.remove(i);
            cache.remove(i);
        }
        let fp = section_data_fingerprint(&section);
        if model
            .row_data(i)
            .is_none_or(|old| old.catalog_index != section.catalog_index)
        {
            model.insert(i, section);
            cache.insert(i, fp);
        } else if cache[i] != fp {
            model.set_row_data(i, section);
            cache[i] = fp;
        }
    }
    while model.row_count() > total {
        model.remove(model.row_count() - 1);
    }
    cache.truncate(total);
}

fn section_data_fingerprint(section: &BoardSection) -> SyncFingerprint {
    let mut fp = Fingerprint::new();
    fp.str(section.addon_base.as_str());
    fp.str(section.catalog_id.as_str());
    fp.str(section.r_type.as_str());
    fp.str(section.title.as_str());
    fp.bool(section.loading);
    fp.str(section.error_message.as_str());
    fp.bool(section.is_continue_watching);
    fp.str(section.poster_shape.as_str());
    let items = &section.items;
    fp.usize(items.row_count());
    for i in 0..items.row_count() {
        if let Some(item) = items.row_data(i) {
            fp.str(item.id.as_str());
            fp.str(item.media_type.as_str());
            fp.str(item.title.as_str());
            fp.str(item.description.as_str());
            fp.str(item.poster_url.as_str());
            fp.str(item.video_id.as_str());
            fp.bool(item.can_play);
            fp.u64(u64::from(item.progress_value.to_bits()));
            fp.bool(item.show_progress);
            fp.usize(item.new_videos.max(0) as usize);
        }
    }
    fp.finish()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn varied_catalogues_cover_every_eligible_title_once() {
        for run in 0..50 {
            let count = rand::random_range(100..400);
            let rows: Vec<_> = (0..rand::random_range(2..10))
                .map(|i| BoardSection {
                    items: slint::ModelRc::new(slint::VecModel::from(
                        (0..count)
                            .filter(|_| i == 0 || rand::random_bool(0.3))
                            .map(|n| MediaCardItem {
                                id: n.to_string().into(),
                                media_type: "movie".into(),
                                ..Default::default()
                            })
                            .collect::<Vec<_>>(),
                    )),
                    ..Default::default()
                })
                .collect();
            let excluded = (0..count)
                .filter(|_| rand::random_bool(0.25))
                .map(|n| n.to_string())
                .collect::<std::collections::HashSet<_>>();
            let (_, pool) = fresh_sections(&rows, &excluded, run % 2 == 0);
            assert_eq!(pool.len() + excluded.len(), count);
            let unique = pool
                .iter()
                .map(|card| card.id.to_string())
                .collect::<std::collections::HashSet<_>>();
            assert!(unique.is_disjoint(&excluded));
            assert_eq!(unique.len(), pool.len());
        }
    }

    #[test]
    fn shuffled_features_ignore_history_saved_titles_and_duplicates() {
        let row = |watching, ids: &[&str]| BoardSection {
            is_continue_watching: watching,
            items: slint::ModelRc::new(slint::VecModel::from(
                ids.iter()
                    .map(|&id| MediaCardItem {
                        id: id.into(),
                        media_type: "series".into(),
                        ..Default::default()
                    })
                    .collect::<Vec<_>>(),
            )),
            ..Default::default()
        };
        let rows = [
            row(true, &["resume"]),
            row(false, &["fresh", "saved"]),
            row(false, &["fresh", "other"]),
        ];
        let excluded = std::collections::HashSet::from(["saved".to_owned()]);
        let ids = || {
            fresh_sections(&rows, &excluded, true)
                .1
                .into_iter()
                .map(|c| c.id.to_string())
                .collect::<Vec<_>>()
        };
        let first = ids();
        assert_eq!(first, ids());
        assert_eq!(first.len(), 2);
        assert!(first.iter().all(|id| id == "fresh" || id == "other"));
    }

    #[test]
    fn watch_context_requires_matching_series_and_valid_progress() {
        assert_eq!(
            watch_context("series", "tt1", Some("tt1:0:7"), 1, 60_002),
            "S0 E7  ·  2 min left"
        );
        assert_eq!(
            watch_context("series", "tt1", Some("tt11:2:1"), 0, 0),
            "series"
        );
        assert_eq!(
            watch_context("series", "tt1", Some("tt1:2:1:cut"), 20, 10),
            "series"
        );
        assert_eq!(
            watch_context("movie", "tt1", Some("tt1:1:1"), 150, 60_150),
            "1 min left"
        );
        assert_eq!(
            watch_context("series", "id", Some("id:1:13"), 7, 0),
            "S1 E13"
        );
        assert_eq!(watch_context("movie", "tt1", None, u64::MAX, 12), "movie");
    }

    fn rows(ids: &[i32]) -> Vec<BoardSection> {
        ids.iter()
            .map(|&catalog_index| BoardSection {
                catalog_index,
                ..Default::default()
            })
            .collect()
    }

    #[test]
    fn lazy_shelves_keep_model_and_cache_aligned() {
        let model = slint::VecModel::from(rows(&[-1, 0, 1, 2, 3]));
        let mut cache = Vec::new();
        for ids in [
            &[-1, 0, 2, 3, 4][..],
            &[0, 2, 4],
            &[-1, 0, 1, 2, 4],
            &[],
            &[1],
        ] {
            reconcile_sections(&model, &mut cache, rows(ids));
            assert_eq!(
                model
                    .iter()
                    .map(|row| row.catalog_index)
                    .collect::<Vec<_>>(),
                ids
            );
            assert_eq!(cache.len(), ids.len());
        }
    }

    #[test]
    fn same_title_new_episode_refreshes_resume_data() {
        let model = slint::VecModel::from(rows(&[-1]));
        let mut cache = Vec::new();
        for episode in ["one", "two"] {
            let mut next = rows(&[-1]);
            next[0].items = slint::ModelRc::new(slint::VecModel::from(vec![MediaCardItem {
                video_id: episode.into(),
                ..Default::default()
            }]));
            reconcile_sections(&model, &mut cache, next);
            let card = model.row_data(0).unwrap().items.row_data(0).unwrap();
            assert_eq!(card.video_id.as_str(), episode);
        }
    }
}
