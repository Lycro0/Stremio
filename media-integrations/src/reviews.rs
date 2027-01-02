//! Structured public title records. Never use a page's unrelated global video.
use crate::{HTTP_CLIENT, REQUEST_PERMITS};
use moka::future::Cache;
use serde_json::Value;
use std::{sync::LazyLock, time::Duration};

#[derive(Clone, Default, Debug)]
pub struct Review {
    pub critics: Option<String>,
    pub audience: Option<String>,
    pub certificate: Option<String>,
    pub trailer: Option<String>,
    pub count: Option<u64>,
}
static REVIEWS: LazyLock<Cache<String, Review>> = LazyLock::new(|| {
    Cache::builder()
        .max_capacity(256)
        .time_to_live(Duration::from_secs(900))
        .build()
});

fn slug(title: &str) -> String {
    title
        .to_lowercase()
        .replace(['\'', '’'], "")
        .split(|c: char| !c.is_alphanumeric())
        .filter(|v| !v.is_empty())
        .collect::<Vec<_>>()
        .join("_")
}

async fn page(url: &str) -> Option<String> {
    let _permit = REQUEST_PERMITS.acquire().await.ok()?;
    let mut response = HTTP_CLIENT
        .as_ref()
        .ok()?
        .get(url)
        .timeout(Duration::from_secs(3))
        .send()
        .await
        .ok()?
        .error_for_status()
        .ok()?;
    if response.url().scheme() != "https"
        || !matches!(
            response.url().host_str()?,
            "www.rottentomatoes.com" | "www.themoviedb.org"
        )
    {
        return None;
    }
    let mut data = vec![];
    while let Some(chunk) = response.chunk().await.ok()? {
        if data.len() + chunk.len() > 2_000_000 {
            return None;
        }
        data.extend_from_slice(&chunk);
    }
    String::from_utf8(data).ok()
}

pub async fn lookup(title: &str, year: &str, series: bool) -> Review {
    let Some(year) = year
        .get(..4)
        .filter(|s| s.bytes().all(|c| c.is_ascii_digit()))
    else {
        return Review::default();
    };
    let name = slug(title);
    if name.is_empty() || name.len() > 128 {
        return Review::default();
    }
    let kind = if series { "tv" } else { "m" };
    let base = format!("https://www.rottentomatoes.com/{kind}/{name}");
    REVIEWS
        .get_with(format!("{base}/{year}"), async {
            for url in [&base, &format!("{base}_{year}")] {
                if let Some(html) = page(url).await
                    && let Some(review) = parse(&html, &name, year, series)
                {
                    return review;
                }
            }
            Review::default()
        })
        .await
}

fn percentage(value: &str) -> Option<String> {
    let n = value.trim_end_matches('%').parse::<u8>().ok()?;
    (n <= 100).then(|| format!("{n}%"))
}

/// Some older series only publish an MPX trailer in the title video carousel.
/// Each caption and identifier must belong to the same tile.
fn carousel_trailer(html: &str, name: &str) -> Option<String> {
    let slides = html
        .split_once(r#"data-qa="videos-carousel""#)?
        .1
        .split_once("</carousel-slider>")?
        .0;
    slides.split("<tile-video").skip(1).find_map(|tile| {
        let tile = tile.split_once("</tile-video>")?.0;
        let caption = tile.split_once("alt=\"")?.1.split_once('"')?.0;
        let (title, kind) = caption.rsplit_once(": ")?;
        if slug(title) != name
            || !matches!(
                slug(kind).as_str(),
                "official_trailer"
                    | "series_trailer"
                    | "season_1_trailer"
                    | "trailer"
                    | "trailer_1"
                    | "trailer_2"
                    | "trailer_3"
            )
        {
            return None;
        }
        let provider = tile.split_once("data-mpx-id=\"")?.1.split_once('"')?.0;
        let id = tile.split_once("data-public-id=\"")?.1.split_once('"')?.0;
        (!provider.is_empty()
            && provider.bytes().all(|v| v.is_ascii_digit())
            && (6..=24).contains(&id.len())
            && id
                .bytes()
                .all(|v| v.is_ascii_alphanumeric() || matches!(v, b'_' | b'-')))
        .then(|| format!("https://link.theplatform.com/s/NGweTC/media/{id}?formats=M3U+none"))
    })
}

#[cfg(test)]
#[test]
fn only_match_own_carousel_trailer() {
    let page = r#"<carousel-slider data-qa="videos-carousel"><tile-video alt="Dexter: Series Trailer" data-mpx-id="1234" data-public-id="uY8KGi5l4Lgk"></tile-video></carousel-slider>"#;
    assert!(carousel_trailer(page, "dexter").is_some());
    assert!(carousel_trailer(page, "dexter_new_blood").is_none());
    assert!(
        carousel_trailer(
            &page.replace("Series Trailer", "Red Band Trailer"),
            "dexter"
        )
        .is_none()
    );
    assert!(carousel_trailer(&page.replace("uY8KGi5l4Lgk", "evil/../file"), "dexter").is_none());
}

fn parse(html: &str, name: &str, year: &str, series: bool) -> Option<Review> {
    let json = html
        .split_once("application/ld+json\">")?
        .1
        .split_once("</script>")?
        .0;
    let data: Value = serde_json::from_str(json).ok()?;
    let actual = slug(data["name"].as_str()?);
    let canonical = data["url"].as_str()?;
    if data["@type"] != if series { "TVSeries" } else { "Movie" }
        || !canonical.starts_with(if series {
            "https://www.rottentomatoes.com/tv/"
        } else {
            "https://www.rottentomatoes.com/m/"
        })
        || !data["dateCreated"].as_str()?.starts_with(year)
        || (actual != name && actual != format!("{name}_{year}"))
    {
        return None;
    }
    let mut result = Review::default();
    let video = &data["video"];
    if video["sourceOrganization"] == "MPX"
        && let Some(label) = video["name"].as_str().map(str::to_lowercase)
        && label.contains("trailer")
        && !label.contains("red band")
        && let Some(id) = video["contentUrl"]
            .as_str()
            .and_then(|url| url.strip_prefix(&format!("{canonical}/videos/")))
        && (6..=24).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
    {
        result.trailer = Some(format!(
            "https://link.theplatform.com/s/NGweTC/media/{id}?formats=M3U+none"
        ));
    }
    if result.trailer.is_none() {
        result.trailer = carousel_trailer(html, name);
    }
    result.critics = data["aggregateRating"]["ratingValue"]
        .as_str()
        .and_then(percentage);
    result.count = data["aggregateRating"]["reviewCount"].as_u64();
    result.certificate = data["contentRating"]
        .as_str()
        .filter(|s| s.len() <= 12)
        .map(str::to_owned);
    if let Some(start) = html.find("{\"audienceScore\":")
        && let Some((scores, _)) = html[start..].split_once("</script>")
        && let Ok(scores) = serde_json::from_str::<Value>(scores)
    {
        result.audience = scores["audienceScore"]["scorePercent"]
            .as_str()
            .and_then(percentage);
    }
    Some(result)
}

static TMDB: LazyLock<Cache<String, (String, String)>> = LazyLock::new(|| {
    Cache::builder()
        .max_capacity(256)
        .time_to_live(Duration::from_secs(1800))
        .build()
});

pub async fn community(id: u64, series: bool) -> (String, String) {
    let kind = if series { "tv" } else { "movie" };
    let url = format!("https://www.themoviedb.org/{kind}/{id}");
    TMDB.get_with(url.clone(), async {
        let Some(html) = page(&url).await else {
            return Default::default();
        };
        let score = html
            .split_once("data-percent=\"")
            .and_then(|(_, s)| s.split('"').next())
            .and_then(|s| s.parse::<f32>().ok())
            .filter(|v| *v > 0.0 && *v <= 100.0)
            .map(|v| format!("TMDB  {v:.0}%"))
            .unwrap_or_default();
        let tagline = html
            .split_once("<h3 class=\"tagline\"")
            .and_then(|(_, s)| s.split_once('>'))
            .and_then(|(_, s)| s.split_once('<'))
            .map(|(s, _)| {
                s.trim()
                    .chars()
                    .take(120)
                    .collect::<String>()
                    .replace("&#39;", "'")
                    .replace("&amp;", "&")
            })
            .unwrap_or_default();
        (score, tagline)
    })
    .await
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn match_identity_before_reading_promos() {
        let html = r#"<script type="application/ld+json">{"@type":"Movie","name":"Parasite (2019)","url":"https://www.rottentomatoes.com/m/parasite_2019","dateCreated":"2019-10-11","video":{"name":"Parasite: Trailer 2","sourceOrganization":"MPX","contentUrl":"https://www.rottentomatoes.com/m/parasite_2019/videos/rXKzGClMxf5Z"},"aggregateRating":{"ratingValue":"99"}}</script><script>{"audienceScore":{"scorePercent":"90%"}}</script>"#;
        let result = parse(html, "parasite", "2019", false).unwrap();
        assert_eq!(result.critics.as_deref(), Some("99%"));
        assert_eq!(result.audience.as_deref(), Some("90%"));
        assert!(result.trailer.unwrap().contains("rXKzGClMxf5Z?"));
        assert!(parse(html, "parasite", "2018", false).is_none());
        assert!(parse(html, "parasite", "2019", true).is_none());
        assert!(
            parse(
                &html.replace("rXKzGClMxf5Z", "invalid/url"),
                "parasite",
                "2019",
                false
            )
            .unwrap()
            .trailer
            .is_none()
        );
    }
}
/// Open one muxed rendition so FFmpeg can skip probing every HLS variant.
/// Home and Clips share the cache, so always keep the best compatible HD URL.
static VARIANTS: LazyLock<Cache<String, String>> = LazyLock::new(|| {
    Cache::builder()
        .max_capacity(96)
        .time_to_live(Duration::from_secs(300))
        .build()
});

fn rendition(base: &url::Url, playlist: &str) -> Option<String> {
    let host = base.host_str()?;
    if base.scheme() != "https"
        || !(host.ends_with(".akamaized.net") || host.ends_with(".fandango.com"))
    {
        return None;
    }
    let mut best = None;
    let mut rank = (0u32, 0u64);
    let mut lines = playlist.lines();
    while let Some(line) = lines.next() {
        let Some(stream) = line.strip_prefix("#EXT-X-STREAM-INF:") else {
            continue;
        };
        let Some(path) = lines.next() else {
            break;
        };
        if stream.contains("AUDIO=") || !stream.contains("avc1") {
            continue;
        }
        let Some(height) = stream.split(',').find_map(|field| {
            field
                .trim()
                .strip_prefix("RESOLUTION=")?
                .split_once('x')?
                .1
                .parse::<u32>()
                .ok()
        }) else {
            continue;
        };
        if !(1..=1080).contains(&height) {
            continue;
        }
        let bitrate = stream
            .split(',')
            .find_map(|field| field.trim().strip_prefix("BANDWIDTH=")?.parse::<u64>().ok())
            .unwrap_or_default();
        let quality = (height, bitrate);
        if quality > rank
            && let Ok(url) = base.join(path)
            && url.origin() == base.origin()
            && url.path().ends_with(".m3u8")
            && url.username().is_empty()
            && url.password().is_none()
        {
            best = Some(url.to_string());
            rank = quality;
        }
    }
    best
}

pub async fn preview_stream(master: String) -> String {
    if !master.starts_with("https://link.theplatform.com/s/NGweTC/media/") {
        return master;
    }
    VARIANTS
        .optionally_get_with(master.clone(), async {
            let _permit = REQUEST_PERMITS.acquire().await.ok()?;
            let mut response = HTTP_CLIENT
                .as_ref()
                .ok()?
                .get(&master)
                .timeout(Duration::from_secs(2))
                .send()
                .await
                .ok()?
                .error_for_status()
                .ok()?;
            let mut bytes = Vec::new();
            while let Some(chunk) = response.chunk().await.ok()? {
                if bytes.len() + chunk.len() > 65536 {
                    return None;
                }
                bytes.extend_from_slice(&chunk);
            }
            rendition(response.url(), std::str::from_utf8(&bytes).ok()?)
        })
        .await
        .unwrap_or(master)
}

#[cfg(test)]
#[test]
fn preview_picks_one_safe_muxed_rendition() {
    let base = url::Url::parse("https://vs-prodamdfandango.akamaized.net/film/index.m3u8").unwrap();
    let list = "#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080,CODECS=avc1\nhigh.m3u8\n#EXT-X-STREAM-INF:RESOLUTION=960x540,CODECS=avc1\nsmall.m3u8";
    assert_eq!(
        rendition(&base, list).unwrap(),
        "https://vs-prodamdfandango.akamaized.net/film/high.m3u8"
    );
    for other in [
        "https://example.org/unsafe.m3u8",
        "http://vs-prodamdfandango.akamaized.net/path.m3u8",
        "file:///tmp/file.m3u8",
    ] {
        assert!(
            rendition(&base, &list.replace("high.m3u8", other))
                .unwrap()
                .ends_with("small.m3u8")
        );
    }
}

#[cfg(test)]
#[test]
fn hd_renditions_prefer_bitrate_and_keep_muxed_audio() {
    let base = url::Url::parse("https://video.akamaized.net/master.m3u8").unwrap();
    let list = "#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720,CODECS=avc1
a.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=4500000,RESOLUTION=1280x720,CODECS=avc1
b.m3u8
#EXT-X-STREAM-INF:RESOLUTION=1920x1080,CODECS=avc1,AUDIO=external
video.m3u8";
    assert!(rendition(&base, list).unwrap().ends_with("/b.m3u8"));
    assert!(rendition(&base, &list.replace("avc1", "hvc1")).is_none());
}
