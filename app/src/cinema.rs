//! Supplement existing Core models without changing their identity or selected video.
use crate::{
    MainWindow, PersonTile,
    image_cache::{ArtworkSlot, slot_image},
};
use media_integrations::cinema;
use slint::ComponentHandle;

use crate::profiles;
use std::cell::Cell;

thread_local! {
    static SPOTLIGHT: Cell<Option<tokio::task::JoinHandle<()>>> = const { Cell::new(None) };
}

pub fn cancel_spotlight() {
    if let Some(handle) = SPOTLIGHT.take() {
        handle.abort();
    }
}

// Store reactions in the same profile as the rest of the local viewer settings.
// Disable the buttons during a write so two clicks cannot complete out of order.
pub fn setup(ui: &MainWindow) {
    let weak = ui.as_weak();
    ui.on_change_cinema_enabled(move |enabled| {
        let Some(ui) = weak.upgrade() else { return };
        let mut cfg = crate::config::load_config();
        cfg.cinema_metadata = enabled;
        crate::config::save_config(&cfg);
        ui.set_cinema_enabled(enabled);
        cancel_spotlight();
        ui.set_feature_id(Default::default());
        ui.invoke_spotlight_changed(ui.get_spotlight_index());
    });
    let weak = ui.as_weak();
    ui.on_react(move |value| {
        let Some(ui) = weak.upgrade() else { return };
        if !ui.get_reactions_ready() || !matches!(value.as_str(), "" | "like" | "love") {
            return;
        }
        let key = ui.get_credit_key().to_string();
        let Ok(profile) = profiles::ProfileId::parse(ui.get_reaction_profile().to_string()) else {
            return;
        };
        ui.set_reactions_ready(false);
        let weak = ui.as_weak();
        let value = value.to_string();
        tokio::spawn(async move {
            let field = format!("reaction.{key}");
            let result = if value.is_empty() {
                profiles::delete_setting(&profile, &field).await
            } else {
                profiles::set_setting(&profile, &field, &value).await
            };
            let _ = weak.upgrade_in_event_loop(move |ui| {
                if ui.get_credit_key().as_str() == key
                    && ui.get_reaction_profile().as_str() == profile.as_str()
                {
                    if result.is_ok() {
                        ui.set_reaction(value.into());
                    } else {
                        tracing::warn!("Unable to save profile reaction");
                    }
                    ui.set_reactions_ready(true);
                }
            });
        });
    });
}

pub fn details(ui: &MainWindow, id: &str, kind: &str) {
    let key = format!("{kind}/{id}");
    ui.set_credit_key(key.clone().into());
    ui.set_detail_imdb_url(cinema::imdb_url(id).unwrap_or_default().into());
    ui.set_reaction(Default::default());
    ui.set_reactions_ready(false);
    ui.set_reaction_profile(Default::default());
    if key.len() <= 256 {
        let (weak, key) = (ui.as_weak(), key.clone());
        tokio::spawn(async move {
            let Ok(profile) = profiles::active_profile_id().await else {
                return;
            };
            let Ok(value) = profiles::setting(&profile, &format!("reaction.{key}")).await else {
                return;
            };
            let _ = weak.upgrade_in_event_loop(move |ui| {
                if ui.get_credit_key().as_str() == key {
                    ui.set_reaction_profile(profile.as_str().into());
                    ui.set_reaction(value.unwrap_or_default().into());
                    ui.set_reactions_ready(true);
                }
            });
        });
    }
    ui.set_detail_live_score(Default::default());
    ui.set_detail_live_description(Default::default());
    ui.set_detail_people(Default::default());
    ui.set_detail_tagline(Default::default());
    ui.set_detail_certificate(Default::default());
    ui.set_title_origin(Default::default());
    ui.set_broadcast_info(Default::default());
    ui.set_detail_network(Default::default());
    ui.set_detail_network_url(Default::default());
    let weak = ui.as_weak();
    if !ui.get_cinema_enabled() {
        return;
    }
    if kind == "series" {
        let (weak, key, id) = (weak.clone(), key.clone(), id.to_owned());
        tokio::spawn(async move {
            let Some(info) = cinema::network(&id).await else {
                return;
            };
            let _ = weak.upgrade_in_event_loop(move |ui| {
                if ui.get_credit_key().as_str() != key {
                    return;
                }
                ui.set_broadcast_info(info.schedule.as_str().into());
                ui.set_detail_network(info.label().into());
                ui.set_detail_network_url(info.href.into());
            });
        });
    }
    let (id, kind) = (id.to_owned(), kind.to_owned());
    tokio::spawn(async move {
        let Some(meta) = cinema::title(&kind, &id).await else {
            return;
        };
        let _ = weak.upgrade_in_event_loop(move |ui| {
            if ui.get_credit_key().as_str() != key {
                return;
            }
            let people = meta
                .credits
                .iter()
                .map(|p| {
                    let (photo_url, photo) = slot_image(p.photo.as_ref(), ArtworkSlot::Portrait);
                    PersonTile {
                        name: p.name.as_str().into(),
                        role: p.role.as_str().into(),
                        photo_url,
                        photo,
                        initials: p
                            .name
                            .split_whitespace()
                            .take(2)
                            .filter_map(|word| word.chars().next())
                            .collect::<String>()
                            .to_uppercase()
                            .into(),
                    }
                })
                .collect::<Vec<_>>();
            ui.set_detail_people(slint::ModelRc::new(slint::VecModel::from(people)));
            ui.set_detail_live_score(meta.score.as_str().into());
            ui.set_detail_live_description(meta.summary.as_str().into());
            ui.set_title_origin(meta.origin.as_str().into());
            ui.set_detail_tagline(meta.tagline.as_str().into());
            ui.set_detail_certificate(meta.certification.as_str().into());
        });
    });
}

pub fn spotlight(ui: &MainWindow, kind: &str, id: &str) {
    let key = format!("{kind}/{id}");
    ui.set_feature_id(key.clone().into());
    ui.set_spotlight_score(Default::default());
    ui.set_spotlight_critics(Default::default());
    ui.set_spotlight_audience(Default::default());
    ui.set_spotlight_community(Default::default());
    ui.set_spotlight_more(Default::default());
    ui.set_spotlight_certificate(Default::default());
    ui.set_spotlight_trailer(Default::default());
    ui.set_spotlight_genres(Default::default());
    ui.set_spotlight_network(Default::default());
    ui.set_spotlight_network_url(Default::default());
    ui.set_spotlight_tagline(Default::default());
    cancel_spotlight();
    if !ui.get_cinema_enabled() {
        return;
    }
    let (weak, id, kind) = (ui.as_weak(), id.to_owned(), kind.to_owned());
    let scores = ui.get_extra_ratings();
    let task = tokio::spawn(async move {
        let Some(meta) = cinema::title(&kind, &id).await else {
            return;
        };
        if scores && let Some(number) = meta.tmdb {
            let weak = weak.clone();
            let expected = key.clone();
            let series = kind == "series";
            tokio::spawn(async move {
                let (score, tagline) = media_integrations::reviews::community(number, series).await;
                let _ = weak.upgrade_in_event_loop(move |ui| {
                    if ui.get_extra_ratings() && ui.get_feature_id().as_str() == expected.as_str() {
                        ui.set_spotlight_community(score.trim_start_matches("TMDB").trim().into());
                        if ui.get_spotlight_tagline().is_empty() {
                            ui.set_spotlight_tagline(tagline.into());
                        }
                    }
                });
            });
        }
        let expected = key.clone();
        let _ = weak.upgrade_in_event_loop(move |ui| {
            if !ui.get_cinema_enabled() || ui.get_feature_id().as_str() != expected {
                return;
            }
            if ui.get_spotlight_key().is_empty() && meta.backdrop.is_some() {
                let (key, image) = slot_image(meta.backdrop.as_ref(), ArtworkSlot::Backdrop);
                ui.set_spotlight_key(key);
                ui.set_spotlight_image(image);
            }
            if ui.get_spotlight_logo_key().is_empty() && meta.logo.is_some() {
                let (key, image) = slot_image(meta.logo.as_ref(), ArtworkSlot::Logo);
                ui.set_spotlight_logo_key(key);
                ui.set_spotlight_logo(image);
            }
            if !meta.facts.is_empty() {
                ui.set_spotlight_facts(meta.facts.as_str().into());
            }
            if ui.get_spotlight_synopsis().is_empty() {
                ui.set_spotlight_synopsis(meta.summary.as_str().into());
            }
            if ui.get_spotlight_trailer().is_empty() {
                ui.set_spotlight_trailer(meta.trailer.as_deref().unwrap_or_default().into());
            }
            ui.set_spotlight_score(meta.score.as_str().into());
            ui.set_spotlight_genres(meta.genres.as_str().into());
            if !meta.tagline.is_empty() {
                ui.set_spotlight_tagline(meta.tagline.as_str().into());
            }
        });
        if kind == "series" {
            let Some(info) = cinema::network(&id).await else {
                return;
            };
            let _ = weak.upgrade_in_event_loop(move |ui| {
                if ui.get_cinema_enabled() && ui.get_feature_id().as_str() == key {
                    ui.set_spotlight_network(info.label().into());
                    ui.set_spotlight_network_url(info.href.into());
                }
            });
        }
    });
    SPOTLIGHT.set(Some(task));
}
