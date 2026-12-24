//! UniFFI bridge for `rawmakase-extensions` plugin store:
//! list, install (`.rmext`), enable/disable, and remove extensions.

use crate::editor::{EditorError, Kind, Result};
use rawmakase_extensions::{semver::Version, state::Source, store::Store};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ExtensionInfo {
    pub id: String,
    pub name: String,
    pub version: String,
    pub description: String,
    pub enabled: bool,
}

fn store() -> Store {
    Store::new(rawmakase_protocol::paths::local_data_dir())
}

fn app_version() -> Version {
    Version::parse(env!("CARGO_PKG_VERSION")).unwrap_or_else(|_| Version::new(0, 2, 1))
}

#[uniffi::export]
pub fn list_extensions() -> Result<Vec<ExtensionInfo>> {
    let items = store().list().map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: e.to_string(),
    })?;
    Ok(items
        .into_iter()
        .map(|item| {
            let (name, version, description) = match item.manifest {
                Some(Ok(m)) => (
                    m.extension.name,
                    m.extension.version.to_string(),
                    m.extension.description.unwrap_or_default(),
                ),
                _ => (
                    item.id.clone(),
                    item.entry.active.unwrap_or_default(),
                    String::new(),
                ),
            };
            ExtensionInfo {
                id: item.id,
                name,
                version,
                description,
                enabled: item.entry.enabled,
            }
        })
        .collect())
}

#[uniffi::export]
pub fn install_extension_package(package_path: String) -> Result<ExtensionInfo> {
    let source = Source::File {
        path: PathBuf::from(&package_path),
    };
    let installed = store()
        .install(Path::new(&package_path), &source, &app_version())
        .map_err(|e| EditorError::Library {
            kind: Kind::Invalid,
            message: e.to_string(),
        })?;
    let m = installed.manifest.extension;
    Ok(ExtensionInfo {
        id: m.id,
        name: m.name,
        version: m.version.to_string(),
        description: m.description.unwrap_or_default(),
        enabled: true,
    })
}

#[uniffi::export]
pub fn set_extension_enabled(id: String, enabled: bool) -> Result<Vec<ExtensionInfo>> {
    store()
        .set_enabled(&id, enabled, &[])
        .map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: e.to_string(),
        })?;
    list_extensions()
}

#[uniffi::export]
pub fn remove_extension(id: String) -> Result<Vec<ExtensionInfo>> {
    store().remove(&id).map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: e.to_string(),
    })?;
    list_extensions()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_extension_store_lists_cleanly() {
        let tmp = std::env::temp_dir().join("duckdevelop-ext-test-empty");
        let _ = std::fs::remove_dir_all(&tmp);
        let s = Store::new(&tmp);
        assert!(s.list().unwrap().is_empty());
    }

    #[test]
    fn invalid_package_install_returns_error() {
        let tmp = std::env::temp_dir().join("duckdevelop-ext-test-bad");
        let _ = std::fs::remove_dir_all(&tmp);
        let s = Store::new(&tmp);
        let fake = tmp.join("missing.rmext");
        assert!(s.install(&fake, &Source::File { path: fake.clone() }, &app_version()).is_err());
    }
}
