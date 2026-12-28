use std::{
    collections::HashSet,
    fs::{self, OpenOptions},
    io::{self, Write},
    path::{Path, PathBuf},
};

use fs2::FileExt;
use tempfile::NamedTempFile;
use thiserror::Error;

use crate::model::{DownloadItem, DownloadStatus, DownloadStatusKind};

#[derive(Debug, Error)]
pub enum QueueError {
    #[error("佇列輸入輸出錯誤：{0}")]
    Io(#[from] io::Error),
    #[error("佇列 JSON 格式錯誤：{0}")]
    Json(#[from] serde_json::Error),
    #[error("佇列資料驗證失敗：{0}")]
    InvalidData(String),
}

#[derive(Debug, Clone)]
pub struct QueueStore {
    path: PathBuf,
}

#[derive(Debug, Clone, Default)]
pub struct RestoreReport {
    pub items: Vec<DownloadItem>,
    pub resumed: usize,
}

impl QueueStore {
    pub fn new(path: impl Into<PathBuf>) -> Self {
        Self { path: path.into() }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn load(&self) -> Result<RestoreReport, QueueError> {
        let lock = self.acquire_lock(false)?;
        let result = self.load_unlocked();
        finish_with_lock(result, lock)
    }

    pub fn save(&self, items: &[DownloadItem]) -> Result<(), QueueError> {
        let lock = self.acquire_lock(true)?;
        let result = self.save_unlocked(items);
        finish_with_lock(result, lock)
    }

    fn acquire_lock(&self, exclusive: bool) -> Result<fs::File, QueueError> {
        if let Some(parent) = self.path.parent() {
            fs::create_dir_all(parent)?;
        }
        let lock_path = self.path.with_extension("lock");
        let file = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .open(lock_path)?;
        if exclusive {
            FileExt::lock_exclusive(&file)?;
        } else {
            FileExt::lock_shared(&file)?;
        }
        Ok(file)
    }

    fn load_unlocked(&self) -> Result<RestoreReport, QueueError> {
        if !self.path.exists() {
            return Ok(RestoreReport::default());
        }

        let data = fs::read(&self.path)?;
        let mut items: Vec<DownloadItem> = serde_json::from_slice(&data)?;
        validate_items(&items)?;
        let mut resumed = 0;
        for item in &mut items {
            if item.status.kind.is_active() && item.status.kind != DownloadStatusKind::Queued {
                resumed += 1;
                item.status = DownloadStatus::new(DownloadStatusKind::Queued);
                item.progress = 0.0;
                item.speed_text.clear();
                item.eta_text.clear();
                item.detail_message = "已從上次中斷處還原，等待重新下載".to_string();
            }
        }
        Ok(RestoreReport { items, resumed })
    }

    fn save_unlocked(&self, items: &[DownloadItem]) -> Result<(), QueueError> {
        validate_items(items)?;
        let parent = self.path.parent().ok_or_else(|| {
            QueueError::Io(io::Error::new(
                io::ErrorKind::InvalidInput,
                "佇列路徑必須包含父目錄",
            ))
        })?;
        fs::create_dir_all(parent)?;
        let data = serde_json::to_vec_pretty(items)?;

        // NamedTempFile supplies a unique file in the same directory, so persist
        // can atomically replace the destination without a cross-filesystem move.
        let mut temporary = NamedTempFile::new_in(parent)?;
        temporary.write_all(&data)?;
        temporary.as_file().sync_all()?;

        if self.path.exists() {
            let backup = self.path.with_extension("json.bak");
            atomic_copy(&self.path, &backup, parent)?;
        }

        // If replacement fails, tempfile returns the original error and the
        // existing queue remains in place. Backup errors above also abort here.
        temporary
            .persist(&self.path)
            .map_err(|error| QueueError::Io(error.error))?;

        #[cfg(unix)]
        fs::File::open(parent)?.sync_all()?;
        Ok(())
    }
}

fn validate_items(items: &[DownloadItem]) -> Result<(), QueueError> {
    let mut ids = HashSet::new();
    for (index, item) in items.iter().enumerate() {
        if item.id.trim().is_empty() {
            return Err(QueueError::InvalidData(format!("第 {index} 個任務缺少 ID")));
        }
        if !ids.insert(item.id.as_str()) {
            return Err(QueueError::InvalidData(format!(
                "任務 ID 重複：{}",
                item.id
            )));
        }
        let valid_url = url::Url::parse(&item.source_url)
            .ok()
            .map(|url| matches!(url.scheme(), "http" | "https"))
            .unwrap_or(false);
        if !valid_url {
            return Err(QueueError::InvalidData(format!(
                "任務 {} 缺少有效的 sourceURL",
                item.id
            )));
        }
        if item.status.kind.is_active() && item.options.output_directory.as_os_str().is_empty() {
            return Err(QueueError::InvalidData(format!(
                "任務 {} 缺少輸出目錄",
                item.id
            )));
        }
    }
    Ok(())
}

fn finish_with_lock<T>(result: Result<T, QueueError>, lock: fs::File) -> Result<T, QueueError> {
    let unlock_result = FileExt::unlock(&lock);
    match result {
        Err(error) => Err(error),
        Ok(value) => {
            unlock_result?;
            Ok(value)
        }
    }
}

fn atomic_copy(source: &Path, destination: &Path, parent: &Path) -> Result<(), QueueError> {
    let mut input = fs::File::open(source)?;
    let mut temporary = NamedTempFile::new_in(parent)?;
    io::copy(&mut input, &mut temporary)?;
    temporary.as_file().sync_all()?;
    temporary
        .persist(destination)
        .map_err(|error| QueueError::Io(error.error))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::DownloadOptions;

    fn options() -> DownloadOptions {
        DownloadOptions {
            output_directory: PathBuf::from("downloads"),
            ..DownloadOptions::default()
        }
    }

    #[test]
    fn restores_interrupted_items_as_queued() {
        let directory = tempfile::tempdir().unwrap();
        let store = QueueStore::new(directory.path().join("queue.json"));
        let mut item = DownloadItem::new("https://example.com/video", options());
        item.status = DownloadStatus::new(DownloadStatusKind::Downloading);
        item.progress = 0.4;
        store.save(&[item]).unwrap();

        let restored = store.load().unwrap();
        assert_eq!(restored.resumed, 1);
        assert_eq!(restored.items[0].status.kind, DownloadStatusKind::Queued);
        assert_eq!(restored.items[0].progress, 0.0);
    }

    #[test]
    fn missing_queue_is_empty() {
        let directory = tempfile::tempdir().unwrap();
        let store = QueueStore::new(directory.path().join("missing.json"));
        assert!(store.load().unwrap().items.is_empty());
    }

    #[test]
    fn replacement_keeps_previous_version_as_backup() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("queue.json");
        let store = QueueStore::new(&path);
        let first = DownloadItem::new("https://example.com/first", options());
        let second = DownloadItem::new("https://example.com/second", options());

        store.save(&[first.clone()]).unwrap();
        store.save(&[second.clone()]).unwrap();

        assert_eq!(store.load().unwrap().items[0].source_url, second.source_url);
        let backup: Vec<DownloadItem> =
            serde_json::from_slice(&fs::read(path.with_extension("json.bak")).unwrap()).unwrap();
        assert_eq!(backup[0].source_url, first.source_url);
    }

    #[test]
    fn missing_source_url_is_rejected() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("queue.json");
        let store = QueueStore::new(&path);
        let item = DownloadItem::new("https://example.com/video", options());
        let mut value = serde_json::to_value(vec![item]).unwrap();
        value[0].as_object_mut().unwrap().remove("sourceURL");
        fs::write(&path, serde_json::to_vec(&value).unwrap()).unwrap();

        assert!(matches!(store.load(), Err(QueueError::InvalidData(_))));
    }

    #[test]
    fn duplicate_ids_are_rejected() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("queue.json");
        let store = QueueStore::new(&path);
        let first = DownloadItem::new("https://example.com/first", options());
        let mut second = DownloadItem::new("https://example.com/second", options());
        second.id = first.id.clone();
        fs::write(&path, serde_json::to_vec(&[first, second]).unwrap()).unwrap();

        assert!(matches!(store.load(), Err(QueueError::InvalidData(_))));
    }

    #[test]
    fn concurrent_writers_leave_readable_json() {
        let directory = tempfile::tempdir().unwrap();
        let store = QueueStore::new(directory.path().join("queue.json"));
        let mut workers = Vec::new();
        for index in 0..4 {
            let store = store.clone();
            workers.push(std::thread::spawn(move || {
                for revision in 0..10 {
                    let item = DownloadItem::new(
                        format!("https://example.com/{index}/{revision}"),
                        options(),
                    );
                    store.save(&[item]).unwrap();
                }
            }));
        }
        for worker in workers {
            worker.join().unwrap();
        }

        assert_eq!(store.load().unwrap().items.len(), 1);
    }
}
