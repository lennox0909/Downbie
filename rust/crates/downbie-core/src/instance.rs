use std::{
    fs::{self, OpenOptions},
    io,
    path::Path,
};

use fs2::FileExt;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum InstanceLockError {
    #[error("另一個 Downbie Rust 實例已在執行。")]
    AlreadyRunning,
    #[error("無法取得單一實例鎖：{0}")]
    Io(#[from] io::Error),
}

/// Holds an exclusive lock for the entire application lifetime.
///
/// QueueStore's shorter operation locks protect individual file operations;
/// this separate lock prevents two app instances from loading the same revision,
/// starting duplicate downloads, and overwriting each other's queue.
#[derive(Debug)]
pub struct InstanceLock {
    file: fs::File,
}

impl InstanceLock {
    pub fn acquire(path: impl AsRef<Path>) -> Result<Self, InstanceLockError> {
        let path = path.as_ref();
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)?;
        }
        let file = OpenOptions::new()
            .create(true)
            .read(true)
            .write(true)
            .open(path)?;
        match FileExt::try_lock_exclusive(&file) {
            Ok(()) => Ok(Self { file }),
            Err(error) if is_lock_contention(&error) => Err(InstanceLockError::AlreadyRunning),
            Err(error) => Err(InstanceLockError::Io(error)),
        }
    }
}

fn is_lock_contention(error: &io::Error) -> bool {
    if error.kind() == io::ErrorKind::WouldBlock {
        return true;
    }
    match error.raw_os_error() {
        Some(code) => Some(code) == fs2::lock_contended_error().raw_os_error(),
        None => false,
    }
}

impl Drop for InstanceLock {
    fn drop(&mut self) {
        let _ = FileExt::unlock(&self.file);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn second_instance_is_rejected_until_first_lock_is_dropped() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("instance.lock");
        let first = InstanceLock::acquire(&path).unwrap();
        assert!(matches!(
            InstanceLock::acquire(&path),
            Err(InstanceLockError::AlreadyRunning)
        ));
        drop(first);
        let second = InstanceLock::acquire(&path).unwrap();
        drop(second);
    }

    #[test]
    fn would_block_is_contention() {
        assert!(is_lock_contention(&io::Error::from(
            io::ErrorKind::WouldBlock,
        )));
    }

    #[cfg(windows)]
    #[test]
    fn windows_lock_violation_is_contention() {
        // ERROR_LOCK_VIOLATION == 33; fs2 returns this raw value on Windows.
        assert!(is_lock_contention(&io::Error::from_raw_os_error(33)));
    }
}
