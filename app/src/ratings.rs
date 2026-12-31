use std::{
    sync::{Arc, LazyLock, Mutex, OnceLock},
    time::Duration,
};

use futures::{FutureExt, StreamExt, stream::FuturesUnordered};
use moka::future::Cache;
use reqwest::Client;
use serde::Deserialize;
use slint::ComponentHandle;

use crate::MainWindow;

static HTTP_CLIENT: LazyLock<Client> = LazyLock::new(|| {
    Client::builder()
        .timeout(Duration::from_secs(6))
        .user_agent("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36")
        .build()
        .unwrap_or_default()
});

static RATINGS_CACHE: LazyLock<Cache<String, Arc<MediaRatings>>> = LazyLock::new(|| {
    Cache::builder()
        .max_capacity(500)
        .time_to_live(Duration::from_secs(60 * 60))
        .build()
});

static CURRENT_MEDIA_ID: OnceLock<Mutex<String>> = OnceLock::new();

#[derive(Clone, Debug, Default)]
pub struct MediaRatings {
    pub rotten_tomatoes: Option<String>,
    pub metacritic: Option<String>,
    pub letterboxd: Option<String>,
    pub anilist: Option<String>,
    pub kitsu: Option<String>,
}

pub fn clear_current_media() {
    if let Ok(mut id) = CURRENT_MEDIA_ID
        .get_or_init(|| Mutex::new(String::new()))
        .lock()
    {
        id.clear();
    }
}

pub fn fetch_and_project(
    ui_weak: slint::Weak<MainWindow>,
    media_id: String,
    title: String,
    year: Option<String>,
    is_series: bool,
    is_anime: bool,
) {
    let current_slot = CURRENT_MEDIA_ID.get_or_init(|| Mutex::new(String::new()));
    if let Ok(mut current) = current_slot.lock() {
        *current = media_id.clone();
    }

    // Reset current rating UI immediately
    let weak_init = ui_weak.clone();
    let _ = slint::invoke_from_event_loop(move || {
        if let Some(ui) = weak_init.upgrade() {
            ui.set_detail_rt_rating("".into());
            ui.set_detail_fans_rating("".into());
            ui.set_detail_metacritic_rating("".into());
            ui.set_detail_letterboxd_rating("".into());
            ui.set_detail_anilist_rating("".into());
            ui.set_detail_kitsu_rating("".into());
        }
    });

    if title.trim().is_empty() || !crate::config::with_config(|c| c.extra_ratings) {
        return;
    }

    tokio::spawn(async move {
        let cache_key = format!("{}:{}:{is_series}:{is_anime}", media_id, title);
        if let Some(cached) = RATINGS_CACHE.get(&cache_key).await {
            project_if_current(&ui_weak, &media_id, &cached);
            return;
        }

        let mut ratings = MediaRatings::default();

        let mut requests = FuturesUnordered::new();
        requests.push(
            async {
                (
                    "rt",
                    fetch_rotten_tomatoes_rating(&title, year.as_deref(), is_series).await,
                )
            }
            .boxed(),
        );
        requests.push(async { ("mc", fetch_metacritic_rating(&title, is_series).await) }.boxed());
        if is_anime {
            requests.push(async { ("ani", fetch_anilist_rating(&title).await) }.boxed());
            if !media_id.starts_with("kitsu:") {
                requests.push(async { ("kitsu", fetch_kitsu_rating(&title).await) }.boxed());
            }
        }
        if !is_series {
            requests.push(async { ("lb", fetch_letterboxd_rating(&title).await) }.boxed());
        }
        while let Some((provider, score)) = requests.next().await {
            let Some(score) = score else { continue };
            let slot = match provider {
                "rt" => &mut ratings.rotten_tomatoes,
                "mc" => &mut ratings.metacritic,
                "lb" => &mut ratings.letterboxd,
                "ani" => &mut ratings.anilist,
                "kitsu" => &mut ratings.kitsu,
                _ => continue,
            };
            *slot = Some(score);
            project_if_current(&ui_weak, &media_id, &ratings);
        }
        RATINGS_CACHE.insert(cache_key, Arc::new(ratings)).await;
    });
}

fn project_if_current(ui_weak: &slint::Weak<MainWindow>, target_id: &str, ratings: &MediaRatings) {
    let current_id = CURRENT_MEDIA_ID
        .get_or_init(|| Mutex::new(String::new()))
        .lock()
        .map(|id| id.clone())
        .unwrap_or_default();

    if current_id != target_id {
        return;
    }

    let expected = target_id.to_owned();
    let weak = ui_weak.clone();
    let rt = ratings.rotten_tomatoes.clone().unwrap_or_default();
    let mc = ratings.metacritic.clone().unwrap_or_default();
    let lb = ratings.letterboxd.clone().unwrap_or_default();
    let ani = ratings.anilist.clone().unwrap_or_default();
    let kit = ratings.kitsu.clone().unwrap_or_default();

    let _ = slint::invoke_from_event_loop(move || {
        if CURRENT_MEDIA_ID
            .get()
            .and_then(|id| id.lock().ok())
            .is_none_or(|id| *id != expected)
        {
            return;
        }
        if let Some(ui) = weak.upgrade()
            && ui.get_extra_ratings()
        {
            let (critics, fans) = rt.split_once('|').unwrap_or_default();
            ui.set_detail_rt_rating(critics.into());
            ui.set_detail_fans_rating(fans.into());
            ui.set_detail_metacritic_rating(mc.into());
            ui.set_detail_letterboxd_rating(lb.into());
            ui.set_detail_anilist_rating(ani.into());
            ui.set_detail_kitsu_rating(kit.into());
        }
    });
}

// -----------------------------------------------------------------------------
// Slug Helpers
// -----------------------------------------------------------------------------
fn sanitize_for_slug(title: &str) -> String {
    let title = title.to_lowercase();
    regex_lite_or_str(&title)
}

fn regex_lite_or_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut last_was_dash = false;
    for c in s.chars() {
        if c.is_alphanumeric() {
            out.push(c.to_ascii_lowercase());
            last_was_dash = false;
        } else if !last_was_dash {
            out.push('-');
            last_was_dash = true;
        }
    }
    out.trim_matches('-').to_string()
}

/// Each result is applied separately. A slow service cannot delay the others.
pub fn billboard(ui: &MainWindow, title: String, year: String, series: bool, anime: bool) {
    let key = ui.get_feature_id().to_string();
    let weak = ui.as_weak();
    let show = ui.get_extra_ratings();
    let name = title.clone();
    if !show && !ui.get_direct_trailers() {
        return;
    }
    tokio::spawn(async move {
        let data = media_integrations::reviews::lookup(&title, &year, series).await;
        let _ = weak.upgrade_in_event_loop(move |ui| {
            if ui.get_feature_id().as_str() != key.as_str() {
                return;
            }
            if show && ui.get_extra_ratings() {
                if let Some(value) = data.critics {
                    ui.set_spotlight_critics(value.trim_end_matches('%').into());
                }
                if let Some(value) = data.audience {
                    ui.set_spotlight_audience(value.trim_end_matches('%').into());
                }
                ui.set_spotlight_certificate(data.certificate.unwrap_or_default().into());
            }
        });
    });
    if !show {
        return;
    }
    let key = ui.get_feature_id().to_string();
    let weak = ui.as_weak();
    let title = name;
    tokio::spawn(async move {
        let score = if anime {
            fetch_anilist_rating(&title).await
        } else {
            fetch_metacritic_rating(&title, series).await
        };
        if let Some(score) = score {
            let _ = weak.upgrade_in_event_loop(move |ui| {
                if ui.get_extra_ratings() && ui.get_feature_id().as_str() == key.as_str() {
                    ui.set_spotlight_anime(anime);
                    ui.set_spotlight_more(score.into());
                }
            });
        }
    });
}

// -----------------------------------------------------------------------------
// AniList (GraphQL)
// -----------------------------------------------------------------------------
#[derive(Deserialize)]
struct AniListResponse {
    data: Option<AniListData>,
}

#[derive(Deserialize)]
struct AniListData {
    #[serde(rename = "Media")]
    media: Option<AniListMedia>,
}

#[derive(Deserialize)]
struct AniListMedia {
    #[serde(rename = "averageScore")]
    average_score: Option<i32>,
}

async fn fetch_anilist_rating(title: &str) -> Option<String> {
    let query = "query ($search: String) { Media (search: $search, type: ANIME) { averageScore } }";
    let body = serde_json::json!({
        "query": query,
        "variables": { "search": title }
    });

    let resp = HTTP_CLIENT
        .post("https://graphql.anilist.co")
        .json(&body)
        .send()
        .await
        .ok()?;

    if !resp.status().is_success() {
        return None;
    }

    let data: AniListResponse = resp.json().await.ok()?;
    let score = data.data?.media?.average_score?;
    Some(format!("{score}%"))
}

// -----------------------------------------------------------------------------
// Kitsu (JSON API)
// -----------------------------------------------------------------------------
#[derive(Deserialize)]
struct KitsuResponse {
    data: Option<Vec<KitsuItem>>,
}

#[derive(Deserialize)]
struct KitsuItem {
    attributes: Option<KitsuAttrs>,
}

#[derive(Deserialize)]
struct KitsuAttrs {
    #[serde(rename = "averageRating")]
    average_rating: Option<String>,
}

async fn fetch_kitsu_rating(title: &str) -> Option<String> {
    let q = percent_encoding::utf8_percent_encode(title, percent_encoding::NON_ALPHANUMERIC)
        .to_string();
    let url = format!("https://kitsu.io/api/edge/anime?filter[text]={q}&page[limit]=1");

    let resp = HTTP_CLIENT
        .get(&url)
        .header("Accept", "application/vnd.api+json")
        .send()
        .await
        .ok()?;

    if !resp.status().is_success() {
        return None;
    }

    let data: KitsuResponse = resp.json().await.ok()?;
    let items = data.data?;
    let avg = items
        .first()?
        .attributes
        .as_ref()?
        .average_rating
        .as_ref()?;
    let float_val: f64 = avg.parse().ok()?;
    Some(format!("{:.1}", float_val / 10.0))
}

// -----------------------------------------------------------------------------
// Rotten Tomatoes
// -----------------------------------------------------------------------------
async fn fetch_rotten_tomatoes_rating(
    title: &str,
    year: Option<&str>,
    is_tv: bool,
) -> Option<String> {
    let info = media_integrations::reviews::lookup(title, year?, is_tv).await;
    let critics = info
        .critics
        .as_deref()
        .unwrap_or_default()
        .trim_end_matches('%');
    let fans = info
        .audience
        .as_deref()
        .unwrap_or_default()
        .trim_end_matches('%');
    (!critics.is_empty() || !fans.is_empty()).then(|| format!("{critics}|{fans}"))
}

// -----------------------------------------------------------------------------
// Metacritic
// -----------------------------------------------------------------------------
async fn fetch_metacritic_rating(title: &str, is_tv: bool) -> Option<String> {
    let prefix = if is_tv { "tv" } else { "movie" };
    let slug = sanitize_for_slug(title);
    let url = format!("https://www.metacritic.com/{prefix}/{slug}/");

    let resp = HTTP_CLIENT.get(&url).send().await.ok()?;
    if !resp.status().is_success() {
        return None;
    }

    let html = resp.text().await.ok()?;
    if let Some(val) = parse_json_ld_rating(&html) {
        return Some(val);
    }

    // Fallback: regex on c-siteReviewScore
    if let Some(pos) = html.find("c-siteReviewScore") {
        let snippet = html[pos..].chars().take(120).collect::<String>();
        let slice = snippet.as_str();
        if let Some(start) = slice.find("<span>") {
            let num_slice = &slice[start + 6..];
            if let Some(end) = num_slice.find("</span>") {
                let score = num_slice[..end].trim();
                if score.chars().all(|c| c.is_ascii_digit()) && !score.is_empty() {
                    return Some(score.to_string());
                }
            }
        }
    }

    None
}

// -----------------------------------------------------------------------------
// Letterboxd
// -----------------------------------------------------------------------------
async fn fetch_letterboxd_rating(title: &str) -> Option<String> {
    let slug = sanitize_for_slug(title);
    let url = format!("https://letterboxd.com/film/{slug}/");

    let resp = HTTP_CLIENT.get(&url).send().await.ok()?;
    if !resp.status().is_success() {
        return None;
    }

    let html = resp.text().await.ok()?;
    if let Some(val) = parse_json_ld_rating(&html) {
        if let Ok(float_val) = val.parse::<f64>() {
            return Some(format!("{:.1}", float_val));
        }
        return Some(val);
    }

    None
}

// -----------------------------------------------------------------------------
// Shared JSON-LD Extractor
// -----------------------------------------------------------------------------
fn parse_json_ld_rating(html: &str) -> Option<String> {
    let mut search_from = 0;
    while let Some(start) = html[search_from..].find("<script type=\"application/ld+json\">") {
        let script_start = search_from + start + "<script type=\"application/ld+json\">".len();
        if let Some(end) = html[script_start..].find("</script>") {
            let script_content = &html[script_start..script_start + end];
            search_from = script_start + end + 9;

            let clean = script_content.trim();
            if let Ok(json_val) = serde_json::from_str::<serde_json::Value>(clean)
                && let Some(val) = json_val.pointer("/aggregateRating/ratingValue")
            {
                if let Some(str_val) = val.as_str() {
                    return Some(str_val.to_string());
                }
                if let Some(num_val) = val.as_f64() {
                    return Some(format!("{num_val}"));
                }
                if let Some(int_val) = val.as_i64() {
                    return Some(format!("{int_val}"));
                }
            }
        } else {
            break;
        }
    }
    None
}
