use std::{collections::HashSet, path::Path, sync::OnceLock};

use regex::Regex;
use url::Url;

use crate::model::DownloadEvent;

const MAX_FILENAME_BYTES: usize = 200;

pub fn sanitize_filename(raw: &str) -> String {
    let mut mapped = String::with_capacity(raw.len());
    for character in raw.chars() {
        match character {
            '/' => mapped.push('／'),
            ':' => mapped.push('：'),
            '\\' => mapped.push('＼'),
            '*' => mapped.push('＊'),
            '?' => mapped.push('？'),
            '"' => mapped.push('＂'),
            '<' => mapped.push('＜'),
            '>' => mapped.push('＞'),
            '|' => mapped.push('｜'),
            character if character.is_control() => mapped.push(' '),
            character => mapped.push(character),
        }
    }

    let collapsed = mapped.split_whitespace().collect::<Vec<_>>().join(" ");
    let collapsed = collapsed.trim_matches(|character| character == '.' || character == ' ');

    let mut byte_count = 0;
    let mut truncated = String::new();
    for character in collapsed.chars() {
        let character_bytes = character.len_utf8();
        if byte_count + character_bytes > MAX_FILENAME_BYTES {
            break;
        }
        truncated.push(character);
        byte_count += character_bytes;
    }

    truncated
        .trim_matches(|character| character == '.' || character == ' ')
        .to_string()
}

fn clean_speed(speed: &str) -> String {
    let speed = speed.trim();
    if speed.is_empty() || matches!(speed, "Unknown B/s" | "NA" | "N/A") {
        String::new()
    } else {
        speed.to_string()
    }
}

fn clean_eta(eta: &str) -> String {
    let eta = eta.trim();
    if eta.is_empty() || matches!(eta, "Unknown" | "NA" | "N/A") {
        String::new()
    } else {
        eta.to_string()
    }
}

pub fn parse_downbie_line(line: &str) -> Option<Vec<DownloadEvent>> {
    let payload = line.strip_prefix("DOWNBIE|")?;
    let parts = payload.split('|').collect::<Vec<_>>();
    if parts.len() < 4 {
        return None;
    }

    let percent = parts[0].replace('%', "");
    let mut fraction = percent
        .trim()
        .parse::<f64>()
        .ok()
        .map(|value| value / 100.0);

    if fraction.is_none() && parts.len() >= 6 {
        let fragment_index = parts[4].trim().parse::<f64>().ok();
        let fragment_count = parts[5].trim().parse::<f64>().ok();
        if let (Some(index), Some(count)) = (fragment_index, fragment_count) {
            if count > 0.0 {
                fraction = Some(index / count);
            }
        }
    }

    let speed = clean_speed(parts[1]);
    let eta = clean_eta(parts[2]);
    let status = parts[3].trim();
    let mut events = Vec::with_capacity(3);

    match status {
        "downloading" => events.push(DownloadEvent::StageChanged(
            crate::model::DownloadStatus::new(crate::model::DownloadStatusKind::Downloading),
        )),
        "finished" => {
            events.push(DownloadEvent::Progress {
                fraction: 1.0,
                speed: String::new(),
                eta: String::new(),
            });
            events.push(DownloadEvent::StageChanged(
                crate::model::DownloadStatus::new(crate::model::DownloadStatusKind::Postprocessing),
            ));
            // A finished packet is authoritative. Do not let a partial fragment
            // fraction in the same packet move progress backwards from 100%.
            return Some(events);
        }
        _ => {}
    }

    if let Some(fraction) = fraction {
        events.push(DownloadEvent::Progress {
            fraction: fraction.clamp(0.0, 1.0),
            speed,
            eta,
        });
    }

    Some(events)
}

#[derive(Debug, Clone, PartialEq)]
pub struct Aria2Progress {
    pub fraction: f64,
    pub speed: String,
    pub eta: String,
}

pub fn parse_aria2_progress(line: &str) -> Option<Aria2Progress> {
    if !line.contains("[#") || !line.contains("%)") || !line.contains("DL:") {
        return None;
    }

    static PERCENT: OnceLock<Regex> = OnceLock::new();
    static DOWNLOAD: OnceLock<Regex> = OnceLock::new();
    static ETA: OnceLock<Regex> = OnceLock::new();

    let percent = PERCENT.get_or_init(|| Regex::new(r"\((\d{1,3})%\)").unwrap());
    let download = DOWNLOAD.get_or_init(|| Regex::new(r"DL:([^\s\]]+)").unwrap());
    let eta = ETA.get_or_init(|| Regex::new(r"ETA:([^\s\]]+)").unwrap());

    let percent = percent.captures(line)?[1].parse::<f64>().ok()?;
    let speed = download
        .captures(line)
        .map(|captures| format!("{}/s", &captures[1]))
        .unwrap_or_default();
    let eta = eta
        .captures(line)
        .map(|captures| captures[1].to_string())
        .unwrap_or_default();

    Some(Aria2Progress {
        fraction: (percent / 100.0).clamp(0.0, 1.0),
        speed,
        eta,
    })
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IncomingUrl {
    pub url: String,
    pub title: Option<String>,
}

pub fn parse_incoming_url(raw: &str) -> Option<IncomingUrl> {
    let parsed = Url::parse(raw.trim()).ok()?;
    match parsed.scheme() {
        "http" | "https" => Some(IncomingUrl {
            url: parsed.to_string(),
            title: None,
        }),
        "downbie" => {
            let mut target = None;
            let mut title = None;
            for (key, value) in parsed.query_pairs() {
                match key.as_ref() {
                    "url" => target = Some(value.into_owned()),
                    "title" => {
                        let value = value.trim();
                        if !value.is_empty() {
                            title = Some(value.to_string());
                        }
                    }
                    _ => {}
                }
            }
            let target = Url::parse(&target?).ok()?;
            if !matches!(target.scheme(), "http" | "https") {
                return None;
            }
            Some(IncomingUrl {
                url: target.to_string(),
                title,
            })
        }
        _ => None,
    }
}

pub fn extract_incoming_urls(text: &str) -> Vec<IncomingUrl> {
    static URLS: OnceLock<Regex> = OnceLock::new();
    let regex = URLS
        .get_or_init(|| Regex::new(r#"(?i)(https?://[^\s\"'<>]+|downbie://[^\s\"'<>]+)"#).unwrap());

    let mut seen = HashSet::new();
    let mut results = Vec::new();
    for captures in regex.captures_iter(text) {
        let raw = captures[1]
            .trim_end_matches(|character| matches!(character, ')' | ',' | '.' | ';' | '!' | '?'));
        if let Some(incoming) = parse_incoming_url(raw) {
            if seen.insert(incoming.url.clone()) {
                results.push(incoming);
            }
        }
    }
    results
}

pub fn is_generic_stream_title(title: &str) -> bool {
    const GENERIC_NAMES: &[&str] = &[
        "index",
        "master",
        "playlist",
        "chunklist",
        "manifest",
        "video",
        "audio",
        "stream",
        "media",
        "output",
        "play",
        "player",
        "embed",
        "watch",
        "hls",
        "dash",
        "main",
        "_tpl_",
        "tpl",
        "file",
        "clip",
        "source",
        "raw",
        "default",
        "untitled",
        "720p",
        "1080p",
        "2160p",
        "4k",
        "hd",
        "sd",
    ];

    let lower = title.trim().to_lowercase();
    if GENERIC_NAMES.contains(&lower.as_str()) {
        return true;
    }
    let base = Path::new(&lower)
        .file_stem()
        .and_then(|stem| stem.to_str())
        .unwrap_or(&lower);
    GENERIC_NAMES.contains(&base)
}

pub fn resolve_preferred_title(
    metadata_title: Option<&str>,
    extractor: Option<&str>,
    source_url: &str,
    suggested_title: Option<&str>,
    lock_suggested_title: bool,
) -> Option<String> {
    let metadata = metadata_title.unwrap_or_default().trim();
    let suggested = suggested_title.unwrap_or_default().trim();
    if lock_suggested_title && !suggested.is_empty() {
        return Some(suggested.to_string());
    }

    let is_generic_extractor = extractor
        .map(|value| value.eq_ignore_ascii_case("generic"))
        .unwrap_or(true);
    let url_stem = Url::parse(source_url)
        .ok()
        .and_then(|url| {
            url.path_segments()
                .and_then(|mut segments| segments.next_back())
                .map(str::to_string)
        })
        .and_then(|segment| {
            Path::new(&segment)
                .file_stem()
                .map(|stem| stem.to_string_lossy().to_lowercase())
        })
        .unwrap_or_default();
    let metadata_matches_url = !url_stem.is_empty() && metadata.to_lowercase() == url_stem;

    if !suggested.is_empty()
        && (is_generic_extractor
            || metadata.is_empty()
            || is_generic_stream_title(metadata)
            || metadata_matches_url)
    {
        return Some(suggested.to_string());
    }
    if !metadata.is_empty() && !is_generic_stream_title(metadata) {
        return Some(metadata.to_string());
    }
    if !suggested.is_empty() {
        return Some(suggested.to_string());
    }
    (!metadata.is_empty()).then(|| metadata.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize_uses_full_width_characters_and_trims() {
        assert_eq!(
            sanitize_filename("  a/b:c\\d*e?f\"g<h>i|j.  "),
            "a／b：c＼d＊e？f＂g＜h＞i｜j"
        );
    }

    #[test]
    fn sanitize_respects_utf8_byte_limit() {
        let result = sanitize_filename(&"影片".repeat(200));
        assert!(result.len() <= MAX_FILENAME_BYTES);
        assert!(result.is_char_boundary(result.len()));
        assert!(!result.is_empty());
    }

    #[test]
    fn parses_percent_progress_and_cleans_unknown_values() {
        let events =
            parse_downbie_line("DOWNBIE| 12.5% |Unknown B/s|N/A|downloading|NA|NA").unwrap();
        assert!(events.iter().any(|event| matches!(
            event,
            DownloadEvent::Progress { fraction, speed, eta }
                if (*fraction - 0.125).abs() < f64::EPSILON && speed.is_empty() && eta.is_empty()
        )));
    }

    #[test]
    fn parses_fragment_progress_when_percent_is_unavailable() {
        let events = parse_downbie_line("DOWNBIE|NA|1MiB/s|10s|downloading|3|8").unwrap();
        assert!(events.iter().any(|event| matches!(
            event,
            DownloadEvent::Progress { fraction, .. } if (*fraction - 0.375).abs() < f64::EPSILON
        )));
    }

    #[test]
    fn finished_packet_never_regresses_progress() {
        let events = parse_downbie_line("DOWNBIE|NA|||finished|2|8").unwrap();
        let fractions = events
            .iter()
            .filter_map(|event| match event {
                DownloadEvent::Progress { fraction, .. } => Some(*fraction),
                _ => None,
            })
            .collect::<Vec<_>>();
        assert_eq!(fractions, vec![1.0]);
    }

    #[test]
    fn parses_aria2_progress() {
        let progress =
            parse_aria2_progress("[#a1b2c3 12MiB/100MiB(12%) CN:16 DL:8.5MiB ETA:10s]").unwrap();
        assert!((progress.fraction - 0.12).abs() < f64::EPSILON);
        assert_eq!(progress.speed, "8.5MiB/s");
        assert_eq!(progress.eta, "10s");
    }

    #[test]
    fn extracts_and_deduplicates_urls() {
        let urls = extract_incoming_urls(
            "見 https://example.com/watch?v=1, 以及 https://example.com/watch?v=1",
        );
        assert_eq!(urls.len(), 1);
        assert_eq!(urls[0].url, "https://example.com/watch?v=1");
    }

    #[test]
    fn parses_downbie_scheme() {
        let incoming = parse_incoming_url(
            "downbie://download?url=https%3A%2F%2Fexample.com%2Fvideo&title=My%20Video",
        )
        .unwrap();
        assert_eq!(incoming.url, "https://example.com/video");
        assert_eq!(incoming.title.as_deref(), Some("My Video"));
    }

    #[test]
    fn prefers_suggested_title_for_generic_extractor() {
        assert_eq!(
            resolve_preferred_title(
                Some("index"),
                Some("generic"),
                "https://example.com/index.m3u8",
                Some("Actual title"),
                false,
            )
            .as_deref(),
            Some("Actual title")
        );
    }
}
