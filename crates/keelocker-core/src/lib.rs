mod error;
mod kdbx;
mod models;
mod vault;

pub use error::CoreError;
pub use models::*;
pub use vault::pause::{CorePausedVault, CoreResumedVault};
pub use vault::recovery::{CoreBackup, CoreRecovery, CoreRecoveryResult};
pub use vault::CoreVault;
uniffi::setup_scaffolding!();
