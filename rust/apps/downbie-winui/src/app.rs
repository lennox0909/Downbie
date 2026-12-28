use std::{
    collections::HashMap,
    env,
    path::PathBuf,
    sync::{Arc, Condvar, Mutex},
    thread::{self, JoinHandle},
    time::{Duration, Instant},
};

use downbie_core::{
    CancelToken, DownloadEngine, DownloadError, DownloadEvent, DownloadItem, DownloadOptions,
    DownloadStatus, DownloadStatusKind, InstanceLock, QualityPreset, QueueStore, SubtitleMode,
    ToolPaths, format::extract_incoming_urls,
};
use windows_reactor::*;

#[derive(Default)]
struct WorkerSignal {
    finished: Mutex<bool>,
    wake: Condvar,
}

impl WorkerSignal {
    fn mark_finished(&self) {
        *self.finished.lock().unwrap() = true;
        self.wake.notify_all();
    }

    fn wait_timeout(&self, timeout: Duration) -> bool {
        let finished = self.finished.lock().unwrap();
        if *finished {
            return true;
        }
        let (finished, _) = self
            .wake
            .wait_timeout_while(finished, timeout, |finished| !*finished)
            .unwrap();
        *finished
    }
}

struct SignalOnDrop(Arc<WorkerSignal>);

impl Drop for SignalOnDrop {
    fn drop(&mut self) {
        self.0.mark_finished();
    }
}

struct ActiveDownload {
    cancel: CancelToken,
    worker: Option<JoinHandle<()>>,
    signal: Arc<WorkerSignal>,
}

struct DownbieApp {
    url_input: String,
    output_directory: String,
    yt_dlp_path: String,
    ffmpeg_path: String,
    aria2c_path: String,
    quality_index: usize,
    subtitle_index: usize,
    max_concurrent: usize,
    items: Vec<DownloadItem>,
    active: HashMap<String, ActiveDownload>,
    queue_store: QueueStore,
    _instance_lock: Option<InstanceLock>,
    queue_load_failed: bool,
    persistence_failed: bool,
    notice: String,
}

#[derive(Clone)]
enum DownloadOutcome {
    Completed(Option<PathBuf>),
    Cancelled,
    Failed(String),
}

#[derive(Clone)]
enum Message {
    UrlChanged(String),
    OutputDirectoryChanged(String),
    YtDlpPathChanged(String),
    FFmpegPathChanged(String),
    Aria2cPathChanged(String),
    QualityChanged(Option<usize>),
    SubtitleChanged(Option<usize>),
    MaxConcurrentChanged(Option<f64>),
    AddDownload,
    Cancel(String),
    Retry(String),
    Remove(String),
    ClearFinished,
    DownloadEvent {
        id: String,
        event: DownloadEvent,
    },
    Finished {
        id: String,
        outcome: DownloadOutcome,
    },
}

impl DownbieApp {
    fn current_options(&self) -> DownloadOptions {
        DownloadOptions {
            quality: QualityPreset::from_index(self.quality_index),
            subtitle_mode: SubtitleMode::from_index(self.subtitle_index),
            output_directory: PathBuf::from(self.output_directory.trim()),
            enable_aria2_acceleration: optional_path(&self.aria2c_path).is_some(),
            ..DownloadOptions::default()
        }
    }

    fn tool_paths(&self) -> ToolPaths {
        ToolPaths {
            yt_dlp: optional_path(&self.yt_dlp_path).unwrap_or_else(|| PathBuf::from("yt-dlp.exe")),
            ffmpeg: optional_path(&self.ffmpeg_path),
            aria2c: optional_path(&self.aria2c_path),
        }
    }

    fn save_queue(&mut self) -> bool {
        if self.queue_load_failed || self.persistence_failed {
            return false;
        }
        match self.queue_store.save(&self.items) {
            Ok(()) => true,
            Err(error) => {
                self.persistence_failed = true;
                self.notice = format!(
                    "佇列儲存失敗，已停止派工並取消執行中任務，請檢查磁碟與權限後重新啟動：{error}"
                );
                for active in self.active.values() {
                    active.cancel.cancel();
                }
                false
            }
        }
    }

    fn start_next(&mut self, context: &ComponentContext<Self>) {
        if self.queue_load_failed || self.persistence_failed {
            return;
        }
        while self.active.len() < self.max_concurrent {
            if self.queue_load_failed || self.persistence_failed {
                return;
            }
            let Some(index) = self
                .items
                .iter()
                .position(|item| item.status.kind == DownloadStatusKind::Queued)
            else {
                break;
            };

            let id = self.items[index].id.clone();
            if self.active.contains_key(&id) {
                self.items[index].status =
                    DownloadStatus::failed("任務 ID 重複，已停止以避免工作追蹤錯亂");
                self.notice = format!("偵測到重複任務 ID，已停止派工：{id}");
                let _ = self.save_queue();
                continue;
            }
            self.items[index].status = DownloadStatus::new(DownloadStatusKind::FetchingMetadata);
            self.items[index].detail_message.clear();
            // Persist the selected item before starting any unpersisted work.
            if !self.save_queue() {
                self.items[index].status = DownloadStatus::new(DownloadStatusKind::Queued);
                return;
            }
            let item = self.items[index].clone();
            let paths = self.tool_paths();
            let cancel = CancelToken::new();
            let worker_cancel = cancel.clone();
            let completion = context.completion();
            let event_id = id.clone();
            let finished_id = id.clone();
            let signal = Arc::new(WorkerSignal::default());
            let worker_signal = signal.clone();

            let worker = thread::spawn(move || {
                let _signal = SignalOnDrop(worker_signal);
                let event_completion = completion.clone();
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    DownloadEngine::new().execute_download(
                        &item.source_url,
                        &item.options,
                        &paths,
                        || worker_cancel.is_cancelled(),
                        move |event| {
                            event_completion.clone().complete(Message::DownloadEvent {
                                id: event_id.clone(),
                                event,
                            });
                        },
                    )
                }))
                .unwrap_or_else(|_| Err(DownloadError::Internal("工作執行緒意外終止".to_string())));
                let outcome = match result {
                    Ok(path) => DownloadOutcome::Completed(path),
                    Err(DownloadError::Cancelled) => DownloadOutcome::Cancelled,
                    Err(error) => DownloadOutcome::Failed(error.to_string()),
                };
                let _ = completion.complete(Message::Finished {
                    id: finished_id,
                    outcome,
                });
            });

            self.active.insert(
                id,
                ActiveDownload {
                    cancel,
                    worker: Some(worker),
                    signal,
                },
            );
        }
        let _ = self.save_queue();
    }

    fn download_row(&self, item: &DownloadItem, context: &mut ViewContext<Self>) -> View {
        let is_running = self.active.contains_key(&item.id);
        let status = if let Some(error) = &item.status.error {
            format!("{}：{error}", item.status.kind.label())
        } else {
            item.status.kind.label().to_string()
        };
        let progress_detail = if item.speed_text.is_empty() && item.eta_text.is_empty() {
            format!("{:.1}%", item.progress * 100.0)
        } else {
            format!(
                "{:.1}%  {}  ETA {}",
                item.progress * 100.0,
                item.speed_text,
                item.eta_text
            )
        };
        let detail = if item.detail_message.is_empty() {
            progress_detail
        } else {
            format!("{progress_detail}  ·  {}", item.detail_message)
        };

        Border::new()
            .padding(12.0)
            .margin(Thickness::new(0.0, 0.0, 0.0, 8.0))
            .corner_radius(8.0)
            .content(
                StackPanel::new().spacing(6.0).children((
                    TextBlock::new()
                        .text(&item.title)
                        .font_size(16.0)
                        .text_wrapping(TextWrapping::Wrap),
                    TextBlock::new()
                        .text(&item.source_url)
                        .font_size(12.0)
                        .text_wrapping(TextWrapping::Wrap),
                    ProgressBar::new()
                        .minimum(0.0)
                        .maximum(100.0)
                        .value(item.progress * 100.0)
                        .is_indeterminate(
                            item.status.kind == DownloadStatusKind::FetchingMetadata
                                && item.progress == 0.0,
                        )
                        .show_error(item.status.kind == DownloadStatusKind::Failed),
                    TextBlock::new()
                        .text(format!("{status}  ·  {detail}"))
                        .font_size(12.0)
                        .text_wrapping(TextWrapping::Wrap),
                    StackPanel::new()
                        .orientation(Orientation::Horizontal)
                        .spacing(8.0)
                        .children((
                            Button::new()
                                .content("取消")
                                .is_enabled(
                                    is_running || item.status.kind == DownloadStatusKind::Queued,
                                )
                                .on_click(context.message(Message::Cancel(item.id.clone()))),
                            Button::new()
                                .content("重試")
                                .is_enabled(!is_running)
                                .on_click(context.message(Message::Retry(item.id.clone()))),
                            Button::new()
                                .content("移除")
                                .is_enabled(!is_running)
                                .on_click(context.message(Message::Remove(item.id.clone()))),
                        )),
                )),
            )
            .into()
    }
}

impl Component for DownbieApp {
    type Input = ();
    type Message = Message;

    fn create(_input: &(), context: &ComponentContext<Self>) -> Self {
        let queue_path = default_queue_path();
        let queue_store = QueueStore::new(&queue_path);
        let instance_path = queue_path.with_extension("instance.lock");
        let (instance_lock, items, notice, queue_load_failed) =
            match InstanceLock::acquire(instance_path) {
                Err(error) => (
                    None,
                    Vec::new(),
                    format!("無法取得單一實例鎖，已停止儲存及下載：{error}"),
                    true,
                ),
                Ok(lock) => {
                    let (items, notice, failed) = match queue_store.load() {
                        Ok(report) if report.resumed > 0 => (
                            report.items,
                            format!("已還原 {} 個未完成任務，並重新排入佇列。", report.resumed),
                            false,
                        ),
                        Ok(report) => (report.items, String::new(), false),
                        Err(error) => (
                            Vec::new(),
                            format!("佇列載入失敗，已停止自動儲存及下載以避免覆蓋資料：{error}"),
                            true,
                        ),
                    };
                    (Some(lock), items, notice, failed)
                }
            };

        let mut app = Self {
            url_input: String::new(),
            output_directory: default_output_directory().to_string_lossy().into_owned(),
            yt_dlp_path: "yt-dlp.exe".to_string(),
            ffmpeg_path: String::new(),
            aria2c_path: String::new(),
            quality_index: 0,
            subtitle_index: 0,
            max_concurrent: 2,
            items,
            active: HashMap::new(),
            queue_store,
            _instance_lock: instance_lock,
            queue_load_failed,
            persistence_failed: false,
            notice,
        };
        app.start_next(context);
        app
    }

    fn update(&mut self, message: Message, context: &ComponentContext<Self>) {
        match message {
            Message::UrlChanged(value) => self.url_input = value,
            Message::OutputDirectoryChanged(value) => self.output_directory = value,
            Message::YtDlpPathChanged(value) => self.yt_dlp_path = value,
            Message::FFmpegPathChanged(value) => self.ffmpeg_path = value,
            Message::Aria2cPathChanged(value) => self.aria2c_path = value,
            Message::QualityChanged(index) => {
                self.quality_index = index.unwrap_or(0).min(QualityPreset::ALL.len() - 1);
            }
            Message::SubtitleChanged(index) => {
                self.subtitle_index = index.unwrap_or(0).min(SubtitleMode::ALL.len() - 1);
            }
            Message::MaxConcurrentChanged(value) => {
                if let Some(value) = value {
                    self.max_concurrent = (value.round() as usize).clamp(1, 10);
                    self.start_next(context);
                }
            }
            Message::AddDownload => {
                if self.queue_load_failed || self.persistence_failed {
                    self.notice =
                        "佇列處於保護狀態，請檢查佇列檔案、磁碟與權限後重新啟動。".to_string();
                    return;
                }
                if self.output_directory.trim().is_empty() {
                    self.notice = "請先指定輸出目錄。".to_string();
                    return;
                }
                let incoming = extract_incoming_urls(&self.url_input);
                if incoming.is_empty() {
                    self.notice =
                        "請輸入至少一個有效的 http、https 或 downbie:// 網址。".to_string();
                    return;
                }

                let count = incoming.len();
                for entry in incoming.into_iter().rev() {
                    let mut options = self.current_options();
                    options.suggested_title = entry.title;
                    self.items.insert(0, DownloadItem::new(entry.url, options));
                }
                self.url_input.clear();
                self.notice = format!("已加入 {count} 個下載任務。");
                self.start_next(context);
            }
            Message::Cancel(id) => {
                if let Some(active) = self.active.get(&id) {
                    active.cancel.cancel();
                    if let Some(item) = self.items.iter_mut().find(|item| item.id == id) {
                        item.detail_message = "正在取消並終止下載程序…".to_string();
                    }
                } else if let Some(item) = self.items.iter_mut().find(|item| item.id == id) {
                    item.status = DownloadStatus::new(DownloadStatusKind::Cancelled);
                    item.speed_text.clear();
                    item.eta_text.clear();
                }
                let _ = self.save_queue();
                self.start_next(context);
            }
            Message::Retry(id) => {
                if self.active.contains_key(&id) {
                    return;
                }
                if let Some(item) = self.items.iter_mut().find(|item| item.id == id) {
                    item.status = DownloadStatus::new(DownloadStatusKind::Queued);
                    item.progress = 0.0;
                    item.speed_text.clear();
                    item.eta_text.clear();
                    item.detail_message.clear();
                }
                self.start_next(context);
            }
            Message::Remove(id) => {
                if self.active.contains_key(&id) {
                    return;
                }
                self.items.retain(|item| item.id != id);
                let _ = self.save_queue();
            }
            Message::ClearFinished => {
                self.items.retain(DownloadItem::is_active);
                let _ = self.save_queue();
            }
            Message::DownloadEvent { id, event } => {
                let should_save = matches!(&event, DownloadEvent::OutputFile(_));
                if let Some(item) = self.items.iter_mut().find(|item| item.id == id) {
                    item.apply_event(event);
                }
                if should_save {
                    let _ = self.save_queue();
                }
            }
            Message::Finished { id, outcome } => {
                let cancel_requested = self
                    .active
                    .get(&id)
                    .map(|active| active.cancel.is_cancelled())
                    .unwrap_or(false);
                if let Some(mut active) = self.active.remove(&id) {
                    if active.signal.wait_timeout(Duration::from_secs(1)) {
                        if let Some(worker) = active.worker.take() {
                            let _ = worker.join();
                        }
                    }
                }
                if let Some(item) = self.items.iter_mut().find(|item| item.id == id) {
                    match outcome {
                        DownloadOutcome::Completed(path) => {
                            item.status = DownloadStatus::new(DownloadStatusKind::Completed);
                            item.progress = 1.0;
                            item.speed_text.clear();
                            item.eta_text.clear();
                            item.detail_message = "下載完成".to_string();
                            if path.is_some() {
                                item.output_file_path = path;
                            }
                        }
                        DownloadOutcome::Cancelled => {
                            item.status = DownloadStatus::new(DownloadStatusKind::Cancelled);
                            item.speed_text.clear();
                            item.eta_text.clear();
                            item.detail_message = "已取消".to_string();
                        }
                        DownloadOutcome::Failed(_) if cancel_requested => {
                            item.status = DownloadStatus::new(DownloadStatusKind::Cancelled);
                            item.speed_text.clear();
                            item.eta_text.clear();
                            item.detail_message = "已取消".to_string();
                        }
                        DownloadOutcome::Failed(error) => {
                            item.status = DownloadStatus::failed(error.clone());
                            item.detail_message = error;
                        }
                    }
                }
                let _ = self.save_queue();
                self.start_next(context);
            }
        }
    }

    fn view(&self, _input: &(), context: &mut ViewContext<Self>) -> View {
        context.window_visuals(
            WindowVisuals::new()
                .client_size(1180.0, 800.0)
                .backdrop(SystemBackdrop::Mica),
        );

        let queue_views: Vec<View> = if self.items.is_empty() {
            vec![
                TextBlock::new()
                    .text("尚無下載任務。請在上方貼上影音網址。")
                    .into(),
            ]
        } else {
            self.items
                .iter()
                .map(|item| self.download_row(item, context))
                .collect()
        };

        let content = Border::new().padding(20.0).content(
            StackPanel::new().spacing(12.0).children((
                TextBlock::new().text("Downbie").font_size(30.0),
                TextBlock::new()
                    .text("Rust Core + WinUI 3 Preview · 實際下載由 yt-dlp / FFmpeg / aria2c 執行")
                    .font_size(12.0),
                TextBox::new()
                    .header("影音網址（支援多行）")
                    .text(&self.url_input)
                    .placeholder_text("https://example.com/watch?v=...")
                    .accepts_return(true)
                    .min_height(64.0)
                    .text_wrapping(TextWrapping::Wrap)
                    .on_text_changed(
                        context.callback(|value| Message::UrlChanged(value.to_string())),
                    ),
                StackPanel::new()
                    .orientation(Orientation::Horizontal)
                    .spacing(10.0)
                    .children((
                        ComboBox::new()
                            .header("畫質")
                            .width(150.0)
                            .items_source(QualityPreset::LABELS)
                            .selected_index(self.quality_index)
                            .on_selection_changed(context.callback(Message::QualityChanged)),
                        ComboBox::new()
                            .header("字幕")
                            .width(160.0)
                            .items_source(SubtitleMode::LABELS)
                            .selected_index(self.subtitle_index)
                            .on_selection_changed(context.callback(Message::SubtitleChanged)),
                        NumberBox::new()
                            .header("同時下載")
                            .width(130.0)
                            .minimum(1.0)
                            .maximum(10.0)
                            .value(Some(self.max_concurrent as f64))
                            .on_value_changed(context.callback(Message::MaxConcurrentChanged)),
                        Button::new()
                            .content("加入下載")
                            .style(ButtonStyle::Accent)
                            .is_enabled(!self.queue_load_failed && !self.persistence_failed)
                            .vertical_alignment(VerticalAlignment::Bottom)
                            .on_click(context.message(Message::AddDownload)),
                    )),
                TextBox::new()
                    .header("輸出目錄")
                    .text(&self.output_directory)
                    .on_text_changed(
                        context
                            .callback(|value| Message::OutputDirectoryChanged(value.to_string())),
                    ),
                StackPanel::new()
                    .orientation(Orientation::Horizontal)
                    .spacing(10.0)
                    .children((
                        TextBox::new()
                            .header("yt-dlp 路徑")
                            .width(360.0)
                            .text(&self.yt_dlp_path)
                            .on_text_changed(
                                context
                                    .callback(|value| Message::YtDlpPathChanged(value.to_string())),
                            ),
                        TextBox::new()
                            .header("FFmpeg 路徑（留空自動偵測）")
                            .width(360.0)
                            .text(&self.ffmpeg_path)
                            .on_text_changed(
                                context.callback(|value| {
                                    Message::FFmpegPathChanged(value.to_string())
                                }),
                            ),
                        TextBox::new()
                            .header("aria2c 路徑（填寫即啟用加速）")
                            .width(360.0)
                            .text(&self.aria2c_path)
                            .on_text_changed(
                                context.callback(|value| {
                                    Message::Aria2cPathChanged(value.to_string())
                                }),
                            ),
                    )),
                StackPanel::new()
                    .orientation(Orientation::Horizontal)
                    .spacing(12.0)
                    .children((
                        TextBlock::new()
                            .text(format!(
                                "{} 個任務 · {} 個執行中",
                                self.items.len(),
                                self.active.len()
                            ))
                            .vertical_alignment(VerticalAlignment::Center),
                        Button::new()
                            .content("清除已完成／失敗／取消")
                            .on_click(context.message(Message::ClearFinished)),
                    )),
                TextBlock::new()
                    .text(&self.notice)
                    .font_size(12.0)
                    .text_wrapping(TextWrapping::Wrap),
                ScrollViewer::new()
                    .height(360.0)
                    .vertical_scroll_bar_visibility(ScrollBarVisibility::Auto)
                    .content(StackPanel::new().children(queue_views)),
            )),
        );

        context.window_frame("Downbie — Rust / WinUI 3", content)
    }
}

impl Drop for DownbieApp {
    fn drop(&mut self) {
        // Signal every worker first, then use one bounded shutdown budget for
        // the whole app instead of allowing an unbounded UI-thread join.
        for active in self.active.values() {
            active.cancel.cancel();
        }
        let deadline = Instant::now() + Duration::from_secs(7);
        for (_, mut active) in self.active.drain() {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if !active.signal.wait_timeout(remaining) {
                // Detach only after the shared deadline expires. The core also
                // has its own cancellation deadline and final kill attempt.
                continue;
            }
            if let Some(worker) = active.worker.take() {
                let _ = worker.join();
            }
        }
    }
}

fn optional_path(value: &str) -> Option<PathBuf> {
    let value = value.trim();
    (!value.is_empty()).then(|| PathBuf::from(value))
}

fn default_output_directory() -> PathBuf {
    env::var_os("USERPROFILE")
        .map(PathBuf::from)
        .unwrap_or_else(|| env::current_dir().unwrap_or_default())
        .join("Downloads")
        .join("Downbie")
}

fn default_queue_path() -> PathBuf {
    env::var_os("LOCALAPPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|| env::current_dir().unwrap_or_default())
        .join("DownbieRust")
        .join("queue.json")
}

pub fn run() {
    App::run_component::<DownbieApp>(()).unwrap();
}
