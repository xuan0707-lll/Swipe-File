// SPDX-License-Identifier: GPL-3.0-only
// Run as a separate binary in a patched throwaway checkout. No Apple login,
// real app data, or network access. The test key lives under a fresh name.
use sidelight_core::swipe_vault;
use sidelight_store::{AccountStore, GsaAccount};
use std::{env, fs, path::PathBuf};

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    anyhow::ensure!(env::args().nth(1).as_deref() == Some("--swipe-self-test"));
    let dir = PathBuf::from(env::var("SWIPE_SYNTHETIC_DIRECTORY")?);
    fs::create_dir(&dir)?;
    let path = dir.join("accounts.vault");
    let result = async {
        let target = Some(path.clone());
        let marker = "swipe-synthetic-token-do-not-persist";
        let mail = "test@example.invalid";
        let mut store = AccountStore::load(&target).await?;
        store.accounts_add_sync(GsaAccount::new(mail.into(), "Test".into(), "0".into(), marker.into(), "".into()))?;
        let first = fs::read(&path)?;
        let never_plain = |bytes: &[u8]| {
            assert!(bytes.starts_with(b"SWIPE-VAULT\x01"));
            for text in [marker, mail] {
                assert!(!bytes.windows(text.len()).any(|w| w == text.as_bytes()));
            }
        };
        never_plain(&first);
        let mut restored = AccountStore::load(&target).await?;
        assert!(restored.get_account(mail).is_some());
        restored.account_select(mail).await?;
        let second = fs::read(&path)?;
        never_plain(&second);
        assert_ne!(first,second);
        assert!(AccountStore::load_sync(&target)?.get_account(mail).is_some());
        assert_eq!(fs::read_dir(&dir)?.count(),1);
        fs::write(&path,&first[..16])?;
        assert!(AccountStore::load(&target).await.is_err());
        println!("PASS real AccountStore sync and async save/read, no plaintext, no staging residue, corrupt storage refused");
        Ok::<_,anyhow::Error>(())
    }.await;
    swipe_vault::forget()?;
    result
}
