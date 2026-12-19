// SPDX-License-Identifier: MPL-2.0
// Storage adapter for Swipe File's private build of Sidelight.
// No plaintext fallback, even in temporary files or after a keychain error.
use std::{fs, io, io::Write, path::Path};
const MAGIC: &[u8] = b"SWIPE-VAULT\x01";
fn denied() -> io::Error {
    io::Error::other("Credential vault unavailable or invalid")
}

pub fn read(path: &Path, role: &[u8]) -> io::Result<String> {
    let bytes = fs::read(path)?;
    let payload = bytes.strip_prefix(MAGIC).ok_or_else(denied)?;
    String::from_utf8(os::open(payload, role)?).map_err(|_| denied())
}

pub fn write(path: &Path, role: &[u8], data: &[u8]) -> io::Result<()> {
    let encrypted = os::seal(data, role)?;
    let mut tmp = tempfile::NamedTempFile::new_in(path.parent().ok_or_else(denied)?)?;
    tmp.write_all(MAGIC)?;
    tmp.write_all(&encrypted)?;
    tmp.as_file().sync_all()?;
    tmp.persist(path).map_err(|e| e.error)?;
    Ok(())
}

pub fn forget() -> io::Result<()> {
    os::forget()
}

#[cfg(target_os = "macos")]
mod os {
    use super::*;
    use ring::{
        aead::*,
        rand::{SecureRandom, SystemRandom},
    };
    use security_framework::passwords::{
        delete_generic_password, get_generic_password, set_generic_password,
    };
    use sha2::{Digest, Sha256};
    const SERVICE: &str = "com.inspirationinbox.SwipeFile.PersonalSigning.v1";
    fn account() -> io::Result<String> {
        if std::env::args().nth(1).as_deref() == Some("--swipe-self-test") {
            return Ok(format!("probe-{}", std::process::id()));
        }
        let home = std::env::var("XDG_CONFIG_HOME").map_err(|_| denied())?;
        if !Path::new(&home).is_absolute() {
            return Err(denied());
        }
        Ok(hex::encode(Sha256::digest(home.as_bytes())))
    }
    fn key(create: bool) -> io::Result<LessSafeKey> {
        let id = account()?;
        let raw = match get_generic_password(SERVICE, &id) {
            Ok(bytes) => bytes,
            Err(e) if create && e.code() == -25300 => {
                let mut key = [0u8; 32];
                SystemRandom::new().fill(&mut key).map_err(|_| denied())?;
                set_generic_password(SERVICE, &id, &key).map_err(|_| denied())?;
                get_generic_password(SERVICE, &id).map_err(|_| denied())?
            }
            Err(_) => return Err(denied()),
        };
        Ok(LessSafeKey::new(
            UnboundKey::new(&AES_256_GCM, &raw).map_err(|_| denied())?,
        ))
    }
    pub fn seal(data: &[u8], role: &[u8]) -> io::Result<Vec<u8>> {
        let mut nonce = [0u8; NONCE_LEN];
        SystemRandom::new().fill(&mut nonce).map_err(|_| denied())?;
        let mut buf = data.to_vec();
        key(true)?
            .seal_in_place_append_tag(
                Nonce::assume_unique_for_key(nonce),
                Aad::from(role),
                &mut buf,
            )
            .map_err(|_| denied())?;
        Ok([nonce.as_slice(), &buf].concat())
    }
    pub fn open(data: &[u8], role: &[u8]) -> io::Result<Vec<u8>> {
        let (iv, ct) = data.split_at_checked(NONCE_LEN).ok_or_else(denied)?;
        let mut buf = ct.to_vec();
        Ok(key(false)?
            .open_in_place(
                Nonce::try_assume_unique_for_key(iv).map_err(|_| denied())?,
                Aad::from(role),
                &mut buf,
            )
            .map_err(|_| denied())?
            .to_vec())
    }
    pub fn forget() -> io::Result<()> {
        match delete_generic_password(SERVICE, &account()?) {
            Ok(()) => Ok(()),
            Err(e) if e.code() == -25300 => Ok(()),
            Err(_) => Err(denied()),
        }
    }
}

#[cfg(windows)]
mod os {
    use super::*;
    use std::ptr::{null, null_mut};
    #[repr(C)]
    struct Blob {
        size: u32,
        ptr: *mut u8,
    }
    impl Blob {
        fn from(data: &[u8]) -> io::Result<Self> {
            Ok(Self {
                size: data.len().try_into().map_err(|_| denied())?,
                ptr: data.as_ptr().cast_mut(),
            })
        }
    }
    #[link(name = "crypt32")]
    unsafe extern "system" {
        fn CryptProtectData(
            data: *const Blob,
            desc: *const u16,
            entropy: *const Blob,
            reserved: *mut u8,
            prompt: *mut u8,
            flags: u32,
            out: *mut Blob,
        ) -> i32;
        fn CryptUnprotectData(
            data: *const Blob,
            desc: *mut *mut u16,
            entropy: *const Blob,
            reserved: *mut u8,
            prompt: *mut u8,
            flags: u32,
            out: *mut Blob,
        ) -> i32;
    }
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn LocalFree(ptr: *mut u8) -> *mut u8;
    }
    fn dpapi(data: &[u8], role: &[u8], protect: bool) -> io::Result<Vec<u8>> {
        let input = Blob::from(data)?;
        let entropy = Blob::from(role)?;
        let mut output = Blob {
            size: 0,
            ptr: null_mut(),
        };
        // CRYPTPROTECT_UI_FORBIDDEN. Never CRYPTPROTECT_LOCAL_MACHINE.
        unsafe {
            let ok = if protect {
                CryptProtectData(
                    &input,
                    null(),
                    &entropy,
                    null_mut(),
                    null_mut(),
                    1,
                    &mut output,
                )
            } else {
                CryptUnprotectData(
                    &input,
                    null_mut(),
                    &entropy,
                    null_mut(),
                    null_mut(),
                    1,
                    &mut output,
                )
            };
            if ok == 0 || output.ptr.is_null() {
                return Err(denied());
            }
            let buffer = std::slice::from_raw_parts_mut(output.ptr, output.size as usize);
            let bytes = buffer.to_vec();
            zeroize::Zeroize::zeroize(buffer);
            LocalFree(output.ptr);
            Ok(bytes)
        }
    }
    pub fn seal(data: &[u8], role: &[u8]) -> io::Result<Vec<u8>> {
        dpapi(data, role, true)
    }
    pub fn open(data: &[u8], role: &[u8]) -> io::Result<Vec<u8>> {
        dpapi(data, role, false)
    }
    pub fn forget() -> io::Result<()> {
        Ok(())
    }
}

// Only synthetic input. The invocation sets XDG_CONFIG_HOME to a new private
// directory in a new process, never a user's signing home.
pub fn self_test() -> io::Result<()> {
    let dir = tempfile::tempdir()?;
    let path = dir.path().join("probe");
    let secret = "private-test-marker-94321";
    let check = || -> io::Result<()> {
        for role in [b"account", b"private"] {
            write(&path, role, secret.as_bytes())?;
            if read(&path, role)? != secret || read(&path, b"unrelated").is_ok() {
                return Err(denied());
            }
            let mut bytes = fs::read(&path)?;
            if bytes.windows(secret.len()).any(|w| w == secret.as_bytes()) {
                return Err(denied());
            }
            bytes.pop();
            fs::write(&path, bytes)?;
            if read(&path, role).is_ok() {
                return Err(denied());
            }
        }
        if fs::read_dir(dir.path())?.count() != 1 {
            return Err(denied());
        }
        Ok(())
    };
    let result = check();
    forget()?;
    result
}
