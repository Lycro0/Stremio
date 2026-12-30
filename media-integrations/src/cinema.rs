//! Optional public catalogue data. Never pass add-on URLs, searches or credentials.
use super::{HTTP_CLIENT, MAX_RESPONSE_BYTES, REQUEST_PERMITS};
use moka::future::Cache;
use serde_json::Value;
use std::{
    collections::HashSet,
    sync::{Arc, LazyLock},
    time::Duration,
};
use url::Url;

#[derive(Clone, Debug, Default)]
pub struct Credit {
    pub name: String,
    pub role: String,
    pub photo: Option<Url>,
}
#[derive(Clone, Debug, Default)]
pub struct Cinema {
    pub credits: Vec<Credit>,
    pub backdrop: Option<Url>,
    pub logo: Option<Url>,
    pub summary: String,
    pub facts: String,
    pub genres: String,
    pub score: String,
    pub tagline: String,
    pub trailer: Option<String>,
    pub certification: String,
}

pub fn imdb_url(id: &str) -> Option<String> {
    valid_id(id).then(|| format!("https://www.imdb.com/title/{id}/"))
}

fn valid_id(id: &str) -> bool {
    (9..=12).contains(&id.len())
        && id
            .strip_prefix("tt")
            .is_some_and(|s| s.bytes().all(|c| c.is_ascii_digit()))
}
fn field(value: &Value, key: &str, n: usize) -> String {
    value[key]
        .as_str()
        .unwrap_or_default()
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .chars()
        .take(n)
        .collect()
}
fn art(value: &Value, key: &str) -> Option<Url> {
    let url = Url::parse(value[key].as_str()?).ok()?;
    (url.scheme() == "https"
        && url.username().is_empty()
        && url.password().is_none()
        && url.port().is_none()
        && matches!(
            url.host_str()?,
            "live.metahub.space"
                | "images.metahub.space"
                | "image.tmdb.org"
                | "images.cinemeta.strem.io"
        ))
    .then_some(url)
}
fn trailer_url(meta: &Value) -> Option<String> {
    let streams = meta["trailerStreams"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|stream| &stream["ytId"]);
    let trailers = meta["trailers"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|item| item["type"] == "Trailer")
        .map(|item| &item["source"]);
    streams
        .chain(trailers)
        .filter_map(Value::as_str)
        .find(|id| {
            id.len() == 11
                && id
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        })
        .map(|id| format!("https://www.youtube.com/watch?v={id}"))
}

fn parse(meta: &Value, id: &str, kind: &str) -> Option<Cinema> {
    if meta["id"] != id || meta["type"] != kind {
        return None;
    }
    let mut credits = vec![];
    let mut seen = HashSet::new();
    for (key, director) in [("credits_crew", true), ("credits_cast", false)] {
        for item in meta[key].as_array().into_iter().flatten() {
            if director && item["job"] != "Director" {
                continue;
            }
            let name = field(item, "name", 80);
            if name.is_empty() || !seen.insert(name.to_lowercase()) {
                continue;
            }
            let role = if director {
                "Director".to_owned()
            } else {
                field(item, "character", 80)
            };
            let photo = item["profile_path"]
                .as_str()
                .and_then(|s| s.strip_prefix('/'))
                .filter(|s| {
                    (5..128).contains(&s.len())
                        && s.ends_with(".jpg")
                        && s[..s.len() - 4]
                            .bytes()
                            .all(|c| c.is_ascii_alphanumeric() || c == b'_' || c == b'-')
                })
                .and_then(|s| Url::parse(&format!("https://image.tmdb.org/t/p/w185/{s}")).ok());
            credits.push(Credit { name, role, photo });
            if credits.len() == 12 || director && credits.len() == 2 {
                break;
            }
        }
    }
    let mut facts = Vec::new();
    let mut release = field(meta, "releaseInfo", 32);
    if let Some((start, end)) = release.split_once(['–', '-'])
        && start == end
    {
        release = start.to_string();
    }
    if !release.is_empty() {
        facts.push(release)
    }
    if kind == "series" {
        let episodes = meta["videos"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|e| e["season"].as_u64().unwrap_or_default() > 0)
            .collect::<Vec<_>>();
        let seasons = episodes
            .iter()
            .map(|e| e["season"].as_u64())
            .collect::<HashSet<_>>()
            .len();
        if seasons > 0 {
            facts.push(format!(
                "{seasons} season{}",
                if seasons == 1 { "" } else { "s" }
            ));
            facts.push(format!(
                "{} episode{}",
                episodes.len(),
                if episodes.len() == 1 { "" } else { "s" }
            ));
        }
    }
    let runtime = field(meta, "runtime", 20);
    if !runtime.is_empty() {
        facts.push(runtime)
    }
    let genres = meta["genres"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .filter(|s| s.len() <= 40)
        .take(4)
        .collect::<Vec<_>>()
        .join("   ·   ");
    let score = meta["imdbRating"]
        .as_f64()
        .or_else(|| meta["imdbRating"].as_str()?.parse().ok())
        .filter(|n| *n > 0.0 && *n <= 10.0)
        .map(|n| format!("{n:.1}"))
        .unwrap_or_default();
    Some(Cinema {
        credits,
        backdrop: art(meta, "background"),
        logo: art(meta, "logo"),
        summary: field(meta, "description", 480),
        facts: facts.join("   ·   "),
        genres,
        score,
        tagline: field(meta, "tagline", 135),
        trailer: trailer_url(meta),
        certification: field(meta, "certification", 18),
    })
}

static CACHE: LazyLock<Cache<String, Arc<Cinema>>> = LazyLock::new(|| {
    Cache::builder()
        .max_capacity(150)
        .time_to_live(Duration::from_secs(3600))
        .build()
});

pub async fn title(kind: &str, id: &str) -> Option<Arc<Cinema>> {
    if !valid_id(id) || !matches!(kind, "movie" | "series") {
        return None;
    }
    CACHE
        .optionally_get_with(format!("{kind}/{id}"), async {
            let _permit = REQUEST_PERMITS.acquire().await.ok()?;
            let mut response = HTTP_CLIENT
                .as_ref()
                .ok()?
                .get(format!(
                    "https://cinemeta-live.strem.io/meta/{kind}/{id}.json"
                ))
                .send()
                .await
                .ok()?
                .error_for_status()
                .ok()?;
            let mut data = Vec::new();
            while let Some(chunk) = response.chunk().await.ok()? {
                if data.len() + chunk.len() > MAX_RESPONSE_BYTES {
                    return None;
                }
                data.extend_from_slice(&chunk);
            }
            let raw: Value = serde_json::from_slice(&data).ok()?;
            Some(Arc::new(parse(&raw["meta"], id, kind)?))
        })
        .await
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn trailer_accepts_only_video_ids() {
        let meta = serde_json::json!({"trailerStreams":[{"ytId":"https://untrusted.invalid"}],
            "trailers":[{"type":"Trailer","source":"KPLWWIOCOOQ"}]});
        assert_eq!(
            trailer_url(&meta).as_deref(),
            Some("https://www.youtube.com/watch?v=KPLWWIOCOOQ")
        );
        assert!(
            trailer_url(&serde_json::json!({"trailerStreams":[{"ytId":"a?b=cde1234"}]})).is_none()
        );
    }

    #[test]
    fn public_ids_only() {
        assert!(valid_id("tt0944947"));
        for id in [
            "tt123456",
            "tt1234567/x",
            "tt1234567?",
            "kitsu:123456",
            "ttabcdefg",
        ] {
            assert!(!valid_id(id))
        }
    }
    #[test]
    fn broadcast_matches_exact_title_and_links_to_show() {
        let raw = json!({"id":34,"externals":{"imdb":"tt1234567"},"webChannel":{"name":"ABC"},"network":{"name":"XYZ"},"rating":{"average":7.1}});
        assert!(broadcast(&raw, "tt7654321").is_none());
        let info = broadcast(&raw, "tt1234567").unwrap();
        assert_eq!(info.network, "ABC");
        assert_eq!(info.label(), "ABC  ·  TVmaze 7.1");
        assert_eq!(info.href, "https://www.tvmaze.com/shows/34");
        assert_eq!(info.rating, "7.1");
        assert!(imdb_url("tt1234567/redirect").is_none());
    }
    #[test]
    fn partial_and_untrusted_metadata_remains_optional() {
        let raw = json!({"type":"movie","id":"tt1234567","description":"A   B",
            "imdbRating":"7.3","background":"https://image.tmdb.org:8080/not-art",
            "logo":"https://live.metahub.space/logo/medium/tt1234567/img",
            "credits_cast":[{"name":"Unknown","profile_path":"/.jpg"}]});
        let meta = parse(&raw, "tt1234567", "movie").unwrap();
        assert_eq!(meta.score, "7.3");
        assert_eq!(meta.summary, "A B");
        assert!(meta.logo.is_some() && meta.backdrop.is_none());
        assert!(meta.credits[0].photo.is_none());
        assert!(parse(&raw, "tt1234567", "series").is_none());
    }

    #[test]
    fn credits_and_identity() {
        let m = json!({"type":"series","id":"tt1234567","releaseInfo":"2026–2026","credits_crew":[{"job":"Director","name":"Mel","profile_path":"/valid.jpg"},{"job":"Writer","name":"Ed"}],"credits_cast":[{"name":"Mel"},{"name":"Paz","character":"Al","profile_path":"//bad.example/foo.jpg"}],"videos":[{"season":0},{"season":1},{"season":1},{"season":3}],"imdbRating":"11","logo":"https://127.0.0.1/p.png"});
        assert!(parse(&m, "tt7654321", "series").is_none());
        let item = parse(&m, "tt1234567", "series").unwrap();
        assert_eq!(item.credits.len(), 2);
        assert!(item.credits[0].photo.is_some());
        assert_eq!(item.credits[1].role, "Al");
        assert!(item.credits[1].photo.is_none() && item.logo.is_none() && item.score.is_empty());
        assert_eq!(item.facts, "2026   ·   2 seasons   ·   3 episodes");
    }
}

#[derive(Clone, Debug)]
pub struct Broadcast {
    pub network: String,
    pub href: String,
    pub rating: String,
}
impl Broadcast {
    pub fn label(&self) -> String {
        let source = format!("TVmaze {}", self.rating);
        if self.network.is_empty() {
            source.trim().to_owned()
        } else {
            format!("{}  ·  {}", self.network, source.trim())
        }
    }
}

fn broadcast(meta: &Value, id: &str) -> Option<Broadcast> {
    if meta["externals"]["imdb"] != id {
        return None;
    }
    let network = ["webChannel", "network"]
        .iter()
        .map(|key| field(&meta[*key], "name", 45))
        .find(|s| !s.is_empty())
        .unwrap_or_default();
    let rating = meta["rating"]["average"]
        .as_f64()
        .filter(|n| *n > 0.0 && *n <= 10.0)
        .map(|n| format!("{n:.1}"))
        .unwrap_or_default();
    if network.is_empty() && rating.is_empty() {
        return None;
    }
    Some(Broadcast {
        network,
        rating,
        href: format!("https://www.tvmaze.com/shows/{}", meta["id"].as_u64()?),
    })
}
static NETWORKS: LazyLock<Cache<String, Broadcast>> = LazyLock::new(|| {
    Cache::builder()
        .max_capacity(150)
        .time_to_live(Duration::from_secs(3600))
        .build()
});
static LOOKUP: LazyLock<Mutex<Option<tokio::time::Instant>>> = LazyLock::new(|| Mutex::new(None));
use tokio::sync::Mutex;

pub async fn network(id: &str) -> Option<Broadcast> {
    if !valid_id(id) {
        return None;
    }
    NETWORKS
        .optionally_get_with(id.to_owned(), async {
            let mut gate = LOOKUP.lock().await;
            if let Some(last) = *gate
                && last.elapsed() < Duration::from_millis(1100)
            {
                return None;
            }
            *gate = Some(tokio::time::Instant::now());
            drop(gate);
            let mut response = HTTP_CLIENT
                .as_ref()
                .ok()?
                .get(format!("https://api.tvmaze.com/lookup/shows?imdb={id}"))
                .send()
                .await
                .ok()?
                .error_for_status()
                .ok()?;
            let mut data = vec![];
            while let Some(chunk) = response.chunk().await.ok()? {
                if data.len() + chunk.len() > 256 * 1024 {
                    return None;
                }
                data.extend_from_slice(&chunk);
            }
            broadcast(&serde_json::from_slice(&data).ok()?, id)
        })
        .await
}
