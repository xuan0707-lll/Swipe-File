"""Apply the local vault adapter to a clean, pinned upstream CLI checkout only."""
import subprocess
import sys
from pathlib import Path

ROOT = Path(sys.argv[1]).resolve()
REV = 'b89b31853a2cf034b384c3b433de98310c48ce50'


def git(*args):
    return subprocess.check_output(['git', '-C', str(ROOT), *args], text=True).strip()


if git('rev-parse', 'HEAD') != REV or git('status', '--porcelain', '--untracked-files=no'):
    raise SystemExit('Use a clean Sidelight 1.1.0 checkout at ' + REV)


def edit(name, *changes):
    path = ROOT / name
    source = path.read_text(encoding='utf8')
    for before, after in changes:
        if source.count(before) != 1:
            raise SystemExit('Unexpected source structure in ' + name)
        source = source.replace(before, after)
    path.write_bytes(source.encode('utf8'))


core = 'crates/sidelight_core/'
cli = 'apps/sidelight-cli/src/'
# The pinned CLI calls this with --udid. An Apple UDID does not equal the
# transient numeric usbmux connection ID. Resolve by serial in this process
# (also on reconnect), prefer the cable, and never select an unrelated device.
edit('crates/sidelight_utils/src/device.rs',
     ('.find(|d| !crate::left_out(d) && d.device_id.to_string() == device_id);',
      '''.filter(|d| !crate::left_out(d) && d.udid.eq_ignore_ascii_case(device_id))
        .max_by_key(|d| matches!(d.connection_type, Connection::Usb));'''))
vault = Path(__file__).with_name('swipe_vault.rs')
(ROOT / core / 'src/swipe_vault.rs').write_bytes(vault.read_bytes())
edit(core + 'src/lib.rs', ('pub mod auth;', 'pub mod swipe_vault;\npub mod auth;'))
edit(core + 'Cargo.toml', ('[dependencies]', """
[target.'cfg(target_os = "macos")'.dependencies]
security-framework = "=3.7.0"
ring = "=0.17.14"

[dependencies]
zeroize = "=1.8.2"
tempfile = "=3.27.0" """.strip()))
lock = (ROOT / 'Cargo.lock').read_text(encoding='utf8')
data = next(p for p in lock.split('[[package]]') if p.startswith('\nname = "sidelight_core"'))
deps = data.split('dependencies = [\n')[1].split(']')[0]
extra = [' "zeroize",', ' "security-framework 3.7.0",', ' "ring",', ' "tempfile",']
edit('Cargo.lock', (data, data.replace(deps, '\n'.join(sorted(set(deps.splitlines()+extra)))+'\n')))

edit('crates/sidelight_store/src/store.rs',
     ('tokio::fs::read_to_string(file).await?', 'sidelight_core::swipe_vault::read(file, b"account")?'),
     ('std::fs::read_to_string(file)?', 'sidelight_core::swipe_vault::read(file, b"account")?'),
     ('tokio::fs::write(file, serde_json::to_string_pretty(self)?).await?',
      'sidelight_core::swipe_vault::write(file, b"account", &serde_json::to_vec(self)?)?'),
     ('std::fs::write(file, serde_json::to_string_pretty(self)?)?',
      'sidelight_core::swipe_vault::write(file, b"account", &serde_json::to_vec(self)?)?'))
edit(core+'src/utils/certificate.rs',
     ('let key_path = keys.join("key.pem");', 'let key_path = keys.join("key.vault");'),
     ('&fs::read_to_string(\n                    &key_path,\n                )?',
      '&crate::swipe_vault::read(&key_path, b"private")?'),
     ('write_private(&key_path, key.to_pkcs8_pem(Default::default())?.as_bytes())?',
      'crate::swipe_vault::write(&key_path, b"private", key.to_pkcs8_pem(Default::default())?.as_bytes())?'))
edit(cli+'commands/mod.rs', ('"accounts.json"', '"accounts.vault"'),
     ('''let (sidelight, impactor) = (base.join("Sidelight"), base.join("PlumeImpactor"));
    let folder = if !sidelight.exists() && impactor.is_dir() {
        impactor
    } else {
        sidelight
    };''', 'let folder = base.join("Sidelight");'))
edit(cli+'commands/sign.rs', ('impl AtTheLimit for AtLimit {', '''impl AtTheLimit for AtLimit {
    fn revoke_own(&mut self, _: &Cert) -> bool { false }'''))
edit(cli+'main.rs', ('sidelight_utils::log_mask::init_logging("debug");', '''
    match std::env::args().nth(1).as_deref() {
        Some("--swipe-self-test") => return Ok(sidelight_core::swipe_vault::self_test()?),
        Some("--swipe-forget") => return Ok(sidelight_core::swipe_vault::forget()?),
        _ => {}
    }
    sidelight_utils::log_mask::init_logging("info");'''))
# A manual revalidation must not erase the currently active machine state
# before Apple accepts a new session for the same account.
# The upstream callback must transfer an owned String. Wipe it on all exits.
edit(core+'src/auth/account/login.rs', ('        let mut reset = false;',
     '        let password = zeroize::Zeroizing::new(password);\n        let mut reset = false;'), ('        routes::forget(&tried.config, &tried.route);', '''
        if std::env::args().nth(1).as_deref() == Some("--swipe-revalidate") {
            return Err(Error::SignInExpired);
        }
        routes::forget(&tried.config, &tried.route);'''))
edit(core+'src/developer/session.rs', ('    pub async fn keep_route(&self) {', """
    pub async fn swipe_save_route(&self) -> std::io::Result<()> {
        let anisette = self.anisette.lock().await;
        let dir = anisette.config.configuration_path();
        if Routes::load(dir).active() != anisette.route {
            Routes::remember(dir, &anisette.route)?;
        }
        Ok(())
    }

    pub async fn keep_route(&self) {"""))
login = Path(__file__).with_name('swipe_login.rs')
(ROOT / cli / 'swipe_login.rs').write_bytes(login.read_bytes())
edit('apps/sidelight-cli/Cargo.toml', ('[dependencies]\n', '[dependencies]\niced = { version = "=0.14.0", default-features = false, features = ["tiny-skia", "thread-pool", "advanced-shaping", "crisp"] }\n'))
package = next(p for p in lock.split('[[package]]') if p.startswith('\nname = "sidelight-cli"'))
edit('Cargo.lock', (package, package.replace(' "idevice",', ' "iced",\n "idevice",')))
edit(cli+'main.rs', ('mod commands;', '#![cfg_attr(windows, windows_subsystem = "windows")]\nmod commands;\nmod swipe_login;'),
     ('#[tokio::main]\nasync fn main()', '''fn main() -> anyhow::Result<()> {
    if matches!(std::env::args().nth(1).as_deref(), Some("--swipe-login" | "--swipe-revalidate")) {
        std::process::exit(swipe_login::run());
    }
    run_cli()
}

#[tokio::main]
async fn run_cli()'''))

# The desktop helper uses the existing remote v3 provider. Don't build the
# optional Android library loader, which needs a separate binary we don't ship.
omni = '3rdparty/omnisette/'
edit(omni+'Cargo.toml',
     ('android-loader = { git = "https://github.com/Dadoum/android-loader", branch = "bigger_pages" }\n', ''))
lib = (ROOT / omni / 'src/lib.rs').read_text(encoding='utf8')
start = lib.index('        // TODO: handle Err because it will just go to remote anisette')
stop = lib.index('        #[cfg(feature = "remote-anisette-v3")]', start)
local = lib.index('\n    pub fn get_ssc_anisette_headers_provider(')
end = lib.index('\n}\n', local)
edit(omni+'src/lib.rs',
     ('use crate::adi_proxy::{ADIProxyAnisetteProvider, ConfigurableADIProxy};\n', ''),
     ('pub mod store_services_core;\n', ''),
     (lib[start:stop], ''), (lib[local:end], ''))

# Match cargo's pruned lockfile without resolving or updating unrelated crates.
lock_path = ROOT / 'Cargo.lock'
chunks = lock_path.read_text(encoding='utf8').split('[[package]]\n')
removed = {'android-loader', 'mach2', 'region', 'sysv64', 'xmas-elf', 'zero'}
kept = [chunks[0]]
for chunk in chunks[1:]:
    name = chunk.split('"', 2)[1]
    if name in removed or chunk.startswith('name = "memmap2"\nversion = "0.5.10"\n'):
        continue
    kept.append(chunk.replace(' "android-loader",\n', '').replace('"memmap2 0.9.10"', '"memmap2"'))
lock_path.write_bytes('[[package]]\n'.join(kept).encode('utf8'))

print('Prepared protected Sidelight helper', REV)
