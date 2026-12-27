use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};

pub struct Onboarding {
    path: PathBuf,
}

impl Onboarding {
    pub fn new(directory: &Path) -> Self {
        Self {
            path: directory.join("onboarding-complete"),
        }
    }

    pub fn required(&self, host_id: &str) -> bool {
        !fs::read(&self.path).is_ok_and(|saved| saved == host_id.as_bytes())
    }

    pub fn complete(&self, host_id: &str) -> io::Result<()> {
        if !self.required(host_id) {
            return Ok(());
        }
        let directory = self.path.parent().ok_or(io::ErrorKind::InvalidInput)?;
        let mut completion = tempfile::NamedTempFile::new_in(directory)?;
        completion.write_all(host_id.as_bytes())?;
        completion.as_file().sync_all()?;
        completion.persist(&self.path)?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn completion_survives_restart_and_belongs_to_the_host_identity() {
        let directory = tempfile::tempdir().unwrap();
        let onboarding = Onboarding::new(directory.path());
        assert!(onboarding.required("original-host"));
        onboarding.complete("original-host").unwrap();

        let restarted = Onboarding::new(directory.path());
        assert!(!restarted.required("original-host"));
        assert!(restarted.required("new-host"));
        restarted.complete("new-host").unwrap();
        restarted.complete("new-host").unwrap();
        assert!(!restarted.required("new-host"));
    }
}
