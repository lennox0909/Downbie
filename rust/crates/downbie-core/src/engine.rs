use std::{
    fs,
    io::{self, BufRead, BufReader, Read},
    path::{Path, PathBuf},
    process::{Command, ExitStatus, Stdio},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
        mpsc::{self, RecvTimeoutError, Sender},
    },
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

use serde_json::Value;
use thiserror::Error;

use crate::{
    format::{
        parse_aria2_progress, parse_downbie_line, resolve_preferred_title, sanitize_filename,
    },
    model::{
        DownloadEvent, DownloadOptions, DownloadStatus, DownloadStatusKind, PostprocessMode,
        QualityPreset, SubtitleMode, VideoMetadata,
    },
};

#[cfg(windows)]
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToolPaths {
    pub yt_dlp: PathBuf,
    pub ffmpeg: Option<PathBuf>,
    pub aria2c: Option<PathBuf>,
}

impl Default for ToolPaths {
    fn default() -> Self {
        Self {
            yt_dlp: PathBuf::from("yt-dlp.exe"),
            ffmpeg: None,
            aria2c: None,
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct CancelToken {
    cancelled: Arc<AtomicBool>,
}

impl CancelToken {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Release);
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Acquire)
    }
}

#[derive(Debug, Error)]
pub enum DownloadError {
    #[error("找不到 yt-dlp，請先安裝或在設定中指定 yt-dlp.exe 路徑。")]
    MissingYtDlp,
    #[error("已取消")]
    Cancelled,
    #[error("下載程序結束異常（代碼 {code}）：{message}")]
    ProcessFailed { code: i32, message: String },
    #[error("無法啟動 {program}：{source}")]
    Spawn {
        program: String,
        #[source]
        source: io::Error,
    },
    #[error("輸入輸出錯誤：{0}")]
    Io(#[from] io::Error),
    #[error("設定錯誤：{0}")]
    InvalidOptions(String),
    #[error("此 Rust 版本尚未支援：{0}")]
    Unsupported(String),
    #[error("下載核心內部錯誤：{0}")]
    Internal(String),
}

#[derive(Debug)]
struct ProcessResult {
    exit_code: i32,
    last_error_line: String,
    cancelled: bool,
}

#[derive(Debug)]
struct StreamLine {
    line: String,
    is_stderr: bool,
}

#[derive(Debug, Default)]
pub struct DownloadEngine;

impl DownloadEngine {
    pub fn new() -> Self {
        Self
    }

    pub fn execute_download<C, E>(
        &self,
        url: &str,
        options: &DownloadOptions,
        paths: &ToolPaths,
        cancelled: C,
        mut on_event: E,
    ) -> Result<Option<PathBuf>, DownloadError>
    where
        C: Fn() -> bool,
        E: FnMut(DownloadEvent),
    {
        if cancelled() {
            return Err(DownloadError::Cancelled);
        }
        if options.output_directory.as_os_str().is_empty() {
            return Err(DownloadError::InvalidOptions(
                "請指定輸出目錄。".to_string(),
            ));
        }
        if paths.yt_dlp.as_os_str().is_empty() {
            return Err(DownloadError::MissingYtDlp);
        }
        if options.postprocess_script_path.is_some() {
            return Err(DownloadError::Unsupported(
                "自訂後製腳本（後續階段）".to_string(),
            ));
        }
        if options.quality != QualityPreset::Audio && options.postprocess == PostprocessMode::HwMp4
        {
            return Err(DownloadError::Unsupported(
                "硬體加速轉碼（後續階段）".to_string(),
            ));
        }

        fs::create_dir_all(&options.output_directory)?;
        if cancelled() {
            return Err(DownloadError::Cancelled);
        }

        on_event(DownloadEvent::StageChanged(DownloadStatus::new(
            DownloadStatusKind::FetchingMetadata,
        )));
        let metadata = self.fetch_metadata(url, options, paths, &cancelled)?;
        let resolved_title = resolve_preferred_title(
            metadata.as_ref().and_then(|value| value.title.as_deref()),
            metadata
                .as_ref()
                .and_then(|value| value.extractor.as_deref()),
            url,
            options.suggested_title.as_deref(),
            options.custom_filename_locked,
        );

        if metadata.is_some() || resolved_title.is_some() {
            let mut effective = metadata.unwrap_or_default();
            if resolved_title.is_some() {
                effective.title = resolved_title.clone();
            }
            on_event(DownloadEvent::MetadataLoaded(effective));
        }

        if cancelled() {
            return Err(DownloadError::Cancelled);
        }

        on_event(DownloadEvent::StageChanged(DownloadStatus::new(
            DownloadStatusKind::Downloading,
        )));
        let arguments =
            build_yt_dlp_arguments_internal(url, options, paths, resolved_title.as_deref(), true);
        let mut captured_file = None;
        let mut result =
            self.run_process_streaming(&paths.yt_dlp, &arguments, &cancelled, &mut |line, _| {
                handle_download_line(line, &mut captured_file, &mut on_event);
            })?;

        if result.exit_code != 0
            && options.subtitle_mode != SubtitleMode::None
            && is_subtitle_download_error(&result.last_error_line)
            && !result.cancelled
        {
            on_event(DownloadEvent::StageChanged(DownloadStatus::new(
                DownloadStatusKind::Downloading,
            )));
            on_event(DownloadEvent::Detail(
                "字幕下載失敗（可能遭網站限流），已改為繼續下載影片…".to_string(),
            ));
            let fallback_arguments = build_yt_dlp_arguments_internal(
                url,
                options,
                paths,
                resolved_title.as_deref(),
                false,
            );
            result = self.run_process_streaming(
                &paths.yt_dlp,
                &fallback_arguments,
                &cancelled,
                &mut |line, _| {
                    handle_download_line(line, &mut captured_file, &mut on_event);
                },
            )?;
        }

        if result.cancelled || cancelled() {
            return Err(DownloadError::Cancelled);
        }
        if result.exit_code != 0 {
            let message = if is_unsupported_url_error(&result.last_error_line) {
                "yt-dlp 不支援直接解析此網址（Unsupported URL），請改用內建瀏覽器嗅探影片串流。"
                    .to_string()
            } else if result.last_error_line.trim().is_empty() {
                "沒有其他錯誤輸出".to_string()
            } else {
                result.last_error_line.clone()
            };
            return Err(DownloadError::ProcessFailed {
                code: result.exit_code,
                message,
            });
        }

        Ok(captured_file)
    }

    fn fetch_metadata(
        &self,
        url: &str,
        options: &DownloadOptions,
        paths: &ToolPaths,
        cancelled: &dyn Fn() -> bool,
    ) -> Result<Option<VideoMetadata>, DownloadError> {
        let mut arguments = vec![
            "--dump-single-json".to_string(),
            "--no-download".to_string(),
            "--no-playlist".to_string(),
            "--no-warnings".to_string(),
            "--skip-download".to_string(),
        ];
        push_request_context(&mut arguments, options);
        arguments.push(url.to_string());

        let mut stdout = String::new();
        let result = self.run_process_streaming(
            &paths.yt_dlp,
            &arguments,
            cancelled,
            &mut |line, is_stderr| {
                if !is_stderr && !line.trim().is_empty() {
                    if !stdout.is_empty() {
                        stdout.push('\n');
                    }
                    stdout.push_str(line.trim());
                }
            },
        )?;
        if result.cancelled {
            return Err(DownloadError::Cancelled);
        }
        if result.exit_code != 0 {
            return Ok(None);
        }

        let Ok(json) = serde_json::from_str::<Value>(&stdout) else {
            return Ok(None);
        };
        Ok(Some(VideoMetadata {
            title: string_field(&json, &["title"]),
            uploader: string_field(&json, &["uploader", "channel"]),
            duration: json.get("duration").and_then(Value::as_f64),
            thumbnail_url: string_field(&json, &["thumbnail"]),
            extractor: string_field(&json, &["extractor_key", "extractor"]),
            webpage_url: string_field(&json, &["webpage_url"]),
            media_url: string_field(&json, &["manifest_url", "url"]),
        }))
    }

    fn run_process_streaming(
        &self,
        program: &Path,
        arguments: &[String],
        cancelled: &dyn Fn() -> bool,
        on_line: &mut dyn FnMut(&str, bool),
    ) -> Result<ProcessResult, DownloadError> {
        let mut command = Command::new(program);
        command
            .args(arguments)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .env("PYTHONUNBUFFERED", "1");
        configure_command(&mut command);

        let mut child = command
            .spawn()
            .map_err(|source| spawn_error(program, source))?;
        let stdout = match child.stdout.take() {
            Some(pipe) => pipe,
            None => {
                let _ = kill_process_tree(&mut child);
                return Err(DownloadError::Io(io::Error::other("無法取得子程序 stdout")));
            }
        };
        let stderr = match child.stderr.take() {
            Some(pipe) => pipe,
            None => {
                let _ = kill_process_tree(&mut child);
                return Err(DownloadError::Io(io::Error::other("無法取得子程序 stderr")));
            }
        };

        let (sender, receiver) = mpsc::channel();
        let stdout_reader = spawn_line_reader(stdout, false, sender.clone());
        let stderr_reader = spawn_line_reader(stderr, true, sender.clone());
        drop(sender);

        let mut exit_status: Option<ExitStatus> = None;
        let mut exit_started: Option<Instant> = None;
        let mut cancel_deadline: Option<Instant> = None;
        let mut channel_disconnected = false;
        let mut last_error_line = String::new();
        let mut cancel_requested = false;

        loop {
            if cancel_deadline.is_some_and(|deadline| Instant::now() >= deadline) {
                break;
            }
            if exit_status.is_some()
                && (channel_disconnected
                    || exit_started
                        .is_some_and(|started| started.elapsed() >= Duration::from_secs(2)))
            {
                break;
            }

            if channel_disconnected {
                // The child closed its pipes but is still running. Keep polling
                // cancellation and try_wait instead of blocking in child.wait().
                thread::sleep(Duration::from_millis(50));
            } else {
                match receiver.recv_timeout(Duration::from_millis(100)) {
                    Ok(stream_line) => {
                        if stream_line.is_stderr
                            && (stream_line.line.contains("ERROR:")
                                || !last_error_line.contains("ERROR:"))
                        {
                            last_error_line = stream_line.line.clone();
                        }
                        let callback_result =
                            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                                on_line(&stream_line.line, stream_line.is_stderr);
                            }));
                        if callback_result.is_err() {
                            let _ = kill_process_tree(&mut child);
                            let _ = child.kill();
                            return Err(DownloadError::Internal("輸出回呼意外終止".to_string()));
                        }
                    }
                    Err(RecvTimeoutError::Timeout) => {}
                    Err(RecvTimeoutError::Disconnected) => channel_disconnected = true,
                }
            }

            if cancelled() && !cancel_requested {
                cancel_requested = true;
                cancel_deadline = Some(Instant::now() + Duration::from_secs(5));
                if let Err(error) = kill_process_tree(&mut child) {
                    last_error_line = format!("終止程序失敗：{error}");
                }
            }

            if exit_status.is_none() {
                match child.try_wait() {
                    Ok(Some(status)) => {
                        exit_status = Some(status);
                        exit_started = Some(Instant::now());
                    }
                    Ok(None) => {}
                    Err(error) => {
                        let _ = kill_process_tree(&mut child);
                        let _ = child.kill();
                        return Err(DownloadError::Io(error));
                    }
                }
            }
        }

        let exit_code = exit_status
            .as_ref()
            .and_then(|status| status.code())
            .unwrap_or(-1);
        if exit_status.is_none() {
            // Final best-effort attempt after the cancellation deadline.
            let _ = child.kill();
        }
        if channel_disconnected {
            let _ = stdout_reader.join();
            let _ = stderr_reader.join();
        }

        Ok(ProcessResult {
            exit_code,
            last_error_line,
            cancelled: cancel_requested || cancelled() || exit_status.is_none(),
        })
    }
}

pub fn build_yt_dlp_arguments(
    url: &str,
    options: &DownloadOptions,
    paths: &ToolPaths,
    preferred_filename_title: Option<&str>,
) -> Vec<String> {
    build_yt_dlp_arguments_internal(url, options, paths, preferred_filename_title, true)
}

fn build_yt_dlp_arguments_internal(
    url: &str,
    options: &DownloadOptions,
    paths: &ToolPaths,
    preferred_filename_title: Option<&str>,
    include_subtitles: bool,
) -> Vec<String> {
    let mut output_template = "%(title).180B.%(ext)s".to_string();
    if let Some(title) = preferred_filename_title {
        let sanitized = sanitize_filename(title);
        if !sanitized.is_empty() {
            output_template = format!("{}.%(ext)s", sanitized.replace('%', "%%"));
        }
    }

    let buffer_mb = options.buffer_size_mb.max(1);
    let fragments = options.concurrent_fragments.clamp(1, 16);
    let mut arguments = vec![
        "--continue".to_string(),
        "--part".to_string(),
        "--buffer-size".to_string(),
        format!("{buffer_mb}M"),
        "-N".to_string(),
        fragments.to_string(),
        "--progress".to_string(),
        "--progress-delta".to_string(),
        "0.2".to_string(),
        "--newline".to_string(),
        "--no-colors".to_string(),
        "--no-playlist".to_string(),
        "--progress-template".to_string(),
        "download:DOWNBIE|%(progress._percent_str)s|%(progress._speed_str)s|%(progress._eta_str)s|%(progress.status)s|%(progress.fragment_index)s|%(progress.fragment_count)s".to_string(),
        "--print".to_string(),
        "after_move:DOWNBIE_FILE|%(filepath)s".to_string(),
        "-P".to_string(),
        options.output_directory.to_string_lossy().into_owned(),
        "-o".to_string(),
        output_template,
    ];

    if let Some(temp_directory) = &options.temp_directory {
        arguments.push("-P".to_string());
        arguments.push(format!("temp:{}", temp_directory.to_string_lossy()));
    }
    if options.minimize_disk_metadata_writes {
        arguments.push("--no-mtime".to_string());
    }

    if options.enable_aria2_acceleration {
        if let Some(aria2c) = &paths.aria2c {
            let connections = options.aria2_connections.clamp(1, 16);
            let cache_mb = (buffer_mb.saturating_mul(2)).clamp(16, 128);
            arguments.push("--downloader".to_string());
            arguments.push(format!("http,https:{}", aria2c.to_string_lossy()));
            arguments.push("--downloader-args".to_string());
            arguments.push(format!(
                "aria2c:-x {connections} -s {connections} -k 1M --disk-cache={cache_mb}M --file-allocation=none --summary-interval=1 --console-log-level=warn"
            ));
        }
    }

    if let Some(ffmpeg) = &paths.ffmpeg {
        // Preserve full custom paths. An unresolved bare name is omitted so
        // yt-dlp can perform its normal PATH lookup instead of treating the
        // name as a missing file in the current working directory.
        let has_directory = ffmpeg
            .parent()
            .map(|parent| !parent.as_os_str().is_empty())
            .unwrap_or(false);
        if has_directory || ffmpeg.is_file() {
            arguments.push("--ffmpeg-location".to_string());
            arguments.push(ffmpeg.to_string_lossy().into_owned());
        }
    }

    push_request_context(&mut arguments, options);

    match options.quality {
        QualityPreset::Best => push_pair(&mut arguments, "-f", "bv*+ba/b"),
        QualityPreset::UHD4K => push_pair(
            &mut arguments,
            "-f",
            "bv*[height<=2160]+ba/b[height<=2160]/b[height<=2160]",
        ),
        QualityPreset::FullHd => push_pair(
            &mut arguments,
            "-f",
            "bv*[height<=1080]+ba/b[height<=1080]/b[height<=1080]",
        ),
        QualityPreset::Hd720 => push_pair(
            &mut arguments,
            "-f",
            "bv*[height<=720]+ba/b[height<=720]/b[height<=720]",
        ),
        QualityPreset::Audio => {
            arguments.push("-x".to_string());
            push_pair(
                &mut arguments,
                "--audio-format",
                options.audio_format.as_str(),
            );
            push_pair(&mut arguments, "--audio-quality", "0");
        }
    }

    if options.quality != QualityPreset::Audio {
        match options.postprocess {
            PostprocessMode::RemuxMp4 => {
                arguments.push("--merge-output-format".to_string());
                arguments.push("mp4".to_string());
                arguments.push("--remux-video".to_string());
                arguments.push("mp4".to_string());
            }
            PostprocessMode::HwMp4 => {
                arguments.push("--merge-output-format".to_string());
                arguments.push("mp4".to_string());
            }
            PostprocessMode::Original => {}
        }
    }

    if include_subtitles {
        match options.subtitle_mode {
            SubtitleMode::None => {}
            SubtitleMode::SeparateSrt | SubtitleMode::Embed => {
                arguments.push("--write-subs".to_string());
                arguments.push("--write-auto-subs".to_string());
                push_pair(&mut arguments, "--sub-langs", &options.subtitle_languages);
                arguments.push("--sleep-subtitles".to_string());
                arguments.push("2".to_string());
                push_pair(&mut arguments, "--convert-subs", "srt");
                if options.subtitle_mode == SubtitleMode::Embed {
                    arguments.push("--embed-subs".to_string());
                }
            }
        }
    }

    arguments.push(url.to_string());
    arguments
}

fn push_pair(arguments: &mut Vec<String>, key: &str, value: &str) {
    arguments.push(key.to_string());
    arguments.push(value.to_string());
}

fn push_request_context(arguments: &mut Vec<String>, options: &DownloadOptions) {
    if let Some(referer) = options
        .referer_url
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
    {
        push_pair(arguments, "--referer", referer);
    }
    if let Some(user_agent) = options
        .user_agent
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty())
    {
        push_pair(arguments, "--user-agent", user_agent);
    }
    if let Some(cookies) = &options.cookies_file_path {
        if cookies.is_file() {
            push_pair(arguments, "--cookies", &cookies.to_string_lossy());
        }
    }
}

fn handle_download_line(
    line: &str,
    captured_file: &mut Option<PathBuf>,
    on_event: &mut dyn FnMut(DownloadEvent),
) {
    if let Some(events) = parse_downbie_line(line) {
        for event in events {
            on_event(event);
        }
        return;
    }

    if let Some(path) = line.strip_prefix("DOWNBIE_FILE|") {
        let path = path.trim();
        if !path.is_empty() {
            let path = PathBuf::from(path);
            *captured_file = Some(path.clone());
            on_event(DownloadEvent::OutputFile(path));
        }
        return;
    }

    if [
        "[Merger]",
        "[VideoRemuxer]",
        "[ExtractAudio]",
        "[EmbedSubtitle]",
    ]
    .iter()
    .any(|marker| line.contains(marker))
    {
        on_event(DownloadEvent::StageChanged(DownloadStatus::new(
            DownloadStatusKind::Postprocessing,
        )));
        on_event(DownloadEvent::Detail(line.to_string()));
        return;
    }

    if let Some(progress) = parse_aria2_progress(line) {
        on_event(DownloadEvent::StageChanged(DownloadStatus::new(
            DownloadStatusKind::Downloading,
        )));
        on_event(DownloadEvent::Progress {
            fraction: progress.fraction,
            speed: progress.speed,
            eta: progress.eta,
        });
    }
}

fn spawn_line_reader<R>(reader: R, is_stderr: bool, sender: Sender<StreamLine>) -> JoinHandle<()>
where
    R: Read + Send + 'static,
{
    thread::spawn(move || {
        let mut reader = BufReader::new(reader);
        let mut bytes = Vec::new();
        loop {
            bytes.clear();
            match reader.read_until(b'\n', &mut bytes) {
                Ok(0) | Err(_) => break,
                Ok(_) => {
                    while matches!(bytes.last(), Some(&b'\n') | Some(&b'\r')) {
                        bytes.pop();
                    }
                    if bytes.is_empty() {
                        continue;
                    }
                    let line = String::from_utf8_lossy(&bytes).into_owned();
                    if sender.send(StreamLine { line, is_stderr }).is_err() {
                        break;
                    }
                }
            }
        }
    })
}

fn configure_command(command: &mut Command) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(CREATE_NO_WINDOW);
    }
    #[cfg(not(windows))]
    let _ = command;
}

fn spawn_error(program: &Path, source: io::Error) -> DownloadError {
    let program_name = program
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or_default()
        .to_lowercase();
    if source.kind() == io::ErrorKind::NotFound && program_name.starts_with("yt-dlp") {
        DownloadError::MissingYtDlp
    } else {
        DownloadError::Spawn {
            program: program.to_string_lossy().into_owned(),
            source,
        }
    }
}

fn kill_process_tree(child: &mut std::process::Child) -> io::Result<()> {
    let pid = child.id();

    #[cfg(windows)]
    {
        let pid = pid.to_string();
        let mut command = Command::new("taskkill");
        command
            .args(["/PID", &pid, "/T", "/F"])
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        configure_command(&mut command);
        if matches!(command.status(), Ok(status) if status.success()) {
            let _ = child.kill();
            return Ok(());
        }
        // Fall through to a direct root-process kill when taskkill is unavailable
        // or unsuccessful; the caller receives that result and applies a deadline.
    }

    #[cfg(not(windows))]
    let _ = pid;
    child.kill()
}

fn string_field(json: &Value, keys: &[&str]) -> Option<String> {
    keys.iter().find_map(|key| {
        json.get(*key)
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|value| !value.is_empty())
            .map(str::to_string)
    })
}

fn is_subtitle_download_error(message: &str) -> bool {
    let lower = message.to_lowercase();
    lower.contains("unable to download video subtitles")
        || lower.contains("failed to download subtitle")
        || (lower.contains("subtitle") && lower.contains("429"))
}

fn is_unsupported_url_error(message: &str) -> bool {
    message.to_lowercase().contains("unsupported url")
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::AudioFormat;

    fn options() -> DownloadOptions {
        DownloadOptions {
            output_directory: PathBuf::from("downloads"),
            ..DownloadOptions::default()
        }
    }

    #[test]
    fn builds_best_quality_arguments_and_escapes_percent() {
        let arguments = build_yt_dlp_arguments(
            "https://example.com/video",
            &options(),
            &ToolPaths::default(),
            Some("100% 影片"),
        );
        assert!(
            arguments
                .windows(2)
                .any(|pair| pair[0] == "-f" && pair[1] == "bv*+ba/b")
        );
        assert!(arguments.contains(&"100%% 影片.%(ext)s".to_string()));
        assert_eq!(
            arguments.last().map(String::as_str),
            Some("https://example.com/video")
        );
    }

    #[test]
    fn builds_audio_arguments_without_video_remux() {
        let options = DownloadOptions {
            quality: QualityPreset::Audio,
            audio_format: AudioFormat::Flac,
            ..options()
        };
        let arguments = build_yt_dlp_arguments(
            "https://example.com/video",
            &options,
            &ToolPaths::default(),
            None,
        );
        assert!(
            arguments
                .windows(2)
                .any(|pair| pair[0] == "--audio-format" && pair[1] == "flac")
        );
        assert!(!arguments.contains(&"--remux-video".to_string()));
    }

    #[test]
    fn builds_embedded_subtitle_arguments() {
        let options = DownloadOptions {
            subtitle_mode: SubtitleMode::Embed,
            ..options()
        };
        let arguments = build_yt_dlp_arguments(
            "https://example.com/video",
            &options,
            &ToolPaths::default(),
            None,
        );
        assert!(arguments.contains(&"--embed-subs".to_string()));
        assert!(arguments.contains(&"--write-auto-subs".to_string()));
    }

    #[test]
    fn builds_aria2_arguments_when_enabled() {
        let options = DownloadOptions {
            enable_aria2_acceleration: true,
            aria2_connections: 8,
            ..options()
        };
        let paths = ToolPaths {
            aria2c: Some(PathBuf::from("tools/aria2c.exe")),
            ..ToolPaths::default()
        };
        let arguments = build_yt_dlp_arguments("https://example.com/video", &options, &paths, None);
        assert!(
            arguments
                .iter()
                .any(|argument| argument.contains("aria2c:-x 8 -s 8"))
        );
    }

    #[test]
    fn preserves_custom_ffmpeg_executable_path() {
        let paths = ToolPaths {
            ffmpeg: Some(PathBuf::from("tools/ffmpeg-custom.exe")),
            ..ToolPaths::default()
        };
        let arguments =
            build_yt_dlp_arguments("https://example.com/video", &options(), &paths, None);
        assert!(arguments.windows(2).any(|pair| {
            pair[0] == "--ffmpeg-location" && pair[1] == "tools/ffmpeg-custom.exe"
        }));
    }

    #[test]
    fn unresolved_bare_ffmpeg_name_uses_ytdlp_path_detection() {
        let paths = ToolPaths {
            ffmpeg: Some(PathBuf::from("definitely-not-installed-ffmpeg.exe")),
            ..ToolPaths::default()
        };
        let arguments =
            build_yt_dlp_arguments("https://example.com/video", &options(), &paths, None);
        assert!(!arguments.contains(&"--ffmpeg-location".to_string()));
    }

    #[test]
    fn capped_quality_never_falls_back_to_uncapped_best() {
        let options = DownloadOptions {
            quality: QualityPreset::FullHd,
            ..options()
        };
        let arguments = build_yt_dlp_arguments(
            "https://example.com/video",
            &options,
            &ToolPaths::default(),
            None,
        );
        let format = arguments
            .windows(2)
            .find(|pair| pair[0] == "-f")
            .map(|pair| pair[1].as_str())
            .unwrap();
        assert!(format.contains("height<=1080"));
        assert!(!format.contains("bv*+ba/b"));
    }

    #[test]
    fn cancellation_precedes_validation_and_filesystem_changes() {
        let cancel = CancelToken::new();
        cancel.cancel();
        let result = DownloadEngine::new().execute_download(
            "https://example.com/video",
            &DownloadOptions::default(),
            &ToolPaths::default(),
            || cancel.is_cancelled(),
            |_| {},
        );
        assert!(matches!(result, Err(DownloadError::Cancelled)));
    }
}
