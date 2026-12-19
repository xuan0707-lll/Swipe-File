//! Dedicated graphical mode of the pinned Sidelight helper (GPL-3.0-only).
//! Uses the same login and two-factor exchange as Sidelight's LoginWindow.
//! No login arguments, prompt parsing, shell, log masking dependency or IPC of secrets.
use iced::{
    Element, Fill, Task,
    widget::{Space, button, column, container, operation, row, text, text_input},
};
use sidelight_core::{
    Error,
    auth::{Account, TwoFactorAction, TwoFactorMethod, TwoFactorRequest},
};
use std::sync::{
    atomic::{AtomicI32, Ordering},
    mpsc,
};
use zeroize::Zeroizing;

const CANCEL: i32 = 2;
const ACCOUNT: i32 = 10;
const LOCKED: i32 = 11;
const NETWORK: i32 = 12;
const CODE: i32 = 13;
const STORE: i32 = 14;
const EXTRA: i32 = 15;
const OTHER: i32 = 16;
const MISMATCH: i32 = 17;

fn revalidating() -> bool {
    std::env::args().nth(1).as_deref() == Some("--swipe-revalidate")
}

fn matches_saved_account(
    old: &sidelight_store::GsaAccount,
    email: &str,
    user: &str,
    team: &str,
) -> bool {
    !user.is_empty()
        && !team.is_empty()
        && old.email().eq_ignore_ascii_case(email)
        && old.adsid() == user
        && old.team_id() == team
}
static RESULT: AtomicI32 = AtomicI32::new(CANCEL);

fn classify(e: &Error) -> i32 {
    match e {
        Error::AuthSrpWithMessage(-20970 | -22406 | -20101, _) => ACCOUNT,
        Error::AuthSrpWithMessage(n, _) if *n == sidelight_core::ACCOUNT_LOCKED => LOCKED,
        Error::SignInExpired | Error::TwoFactor(_) => CODE,
        Error::Anisette(_) | Error::Reqwest(_) => NETWORK,
        Error::ExtraStep(_) => EXTRA,
        _ => OTHER,
    }
}

fn reason(code: i32) -> &'static str {
    match code {
        ACCOUNT => {
            "Apple 未接受账户或密码。请在 iPhone 的“设置 → 你的名字 → 登录与安全性”核对账户。若使用手机号，可改用同一账户登记的邮箱。请核对后再试。"
        }
        LOCKED => "Apple 账户已锁定。请先在受信任的设备上恢复账户。",
        NETWORK => "无法连接验证服务。请检查网络，稍后再试。",
        CODE => "验证码未通过或已过期，请稍后重新验证。",
        MISMATCH => "请使用第一次安装时的 Apple 账户及个人团队。原有登录记录已保留。",
        STORE => "无法加密保存登录资料，安装已停止。请检查系统账户和存储权限。",
        EXTRA => "Apple 要求额外验证。请先在受信任的设备上检查 Apple 账户。",
        _ => "未能建立签名会话。请检查 Apple 开发者账户的状态和协议，稍后再试。",
    }
}

#[derive(Clone)]
enum Msg {
    Email(String),
    Password(String),
    Digits(String),
    Show(bool),
    Next,
    Submit,
    Sms(u32),
    Prompt {
        sms: bool,
        phones: Vec<(u32, String)>,
        refused: bool,
    },
    Finish(i32),
    BackToInput,
    Cancel,
}
impl std::fmt::Debug for Msg {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Sidelight verification")
    }
}
type Answer = Result<TwoFactorAction, String>;

fn normalize_code(s: &str) -> String {
    s.chars()
        .filter_map(|c| match c {
            '0'..='9' => Some(c),
            '０'..='９' => char::from_digit(c as u32 - '０' as u32, 10),
            _ => None,
        })
        .take(6)
        .collect()
}

fn begin(email: String, password: Zeroizing<String>, replies: mpsc::Receiver<Answer>) -> Task<Msg> {
    let (tx, rx) = futures::channel::mpsc::unbounded();
    std::thread::spawn(move || {
        let Ok(rt) = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
        else {
            let _ = tx.unbounded_send(Msg::Finish(OTHER));
            return;
        };
        let end = rt.block_on(async {
            let ask = |r: TwoFactorRequest| {
                let phones = r
                    .trusted_phone_numbers
                    .iter()
                    .map(|p| (p.id, p.last_two_digits.clone()))
                    .collect();
                tx.unbounded_send(Msg::Prompt {
                    sms: r.method == TwoFactorMethod::Sms,
                    phones,
                    refused: r.error.is_some(),
                })
                .map_err(|_| "Window closed".to_string())?;
                replies
                    .recv()
                    .unwrap_or_else(|_| Err("Window closed".into()))
            };
            // A revalidation is an explicit action. A mismatched address must
            // not even start a network request, or select another identity.
            let Ok(mut store) = crate::commands::saved_accounts().await else {
                return STORE;
            };
            let prior = if revalidating() {
                let Some(active) = store.selected_account() else {
                    return STORE;
                };
                if store.accounts().len() != 1 || !active.email().eq_ignore_ascii_case(&email) {
                    return MISMATCH;
                }
                Some(active.clone())
            } else {
                if !store.accounts().is_empty() {
                    return STORE;
                }
                None
            };
            let session = Account::login(
                // Account::login immediately wraps the transferred String in Zeroizing.
                || Ok((email.clone(), String::from(password.as_str()))),
                ask,
                crate::commands::anisette(),
                None,
            )
            .await;
            drop(password);
            let session = match session {
                Ok(s) => s,
                Err(e) => return classify(&e),
            };
            if tx.is_closed() {
                return CANCEL;
            }
            let first_name = session.get_name().0;
            let Ok(developer) =
                sidelight_core::developer::DeveloperSession::using_account(session).await
            else {
                return EXTRA;
            };
            let Ok(teams) = developer.qh_list_teams().await else {
                return EXTRA;
            };
            let [team] = teams.teams.as_slice() else {
                return EXTRA;
            };
            let address = if let Some(ref old) = prior {
                if !matches_saved_account(old, &email, developer.adsid(), &team.team_id) {
                    return MISMATCH;
                }
                old.email().clone()
            } else {
                email
            };
            if tx.is_closed() {
                return CANCEL;
            }
            let account = sidelight_store::GsaAccount::new(
                address,
                first_name,
                developer.adsid().clone(),
                developer.xcode_gs_token().clone(),
                team.team_id.clone(),
            );
            // Commit only a complete validated account. Keep the encrypted
            // certificate keys; no certificate revocation or account deletion.
            let previous = store.clone();
            if store.accounts_add_sync(account).is_err() {
                return STORE;
            }
            // Validate the encrypted record before committing the new route.
            // A failed first login must not leave behind an empty vault.
            let verified = crate::commands::saved_accounts().await.is_ok_and(|a| {
                a.selected_account().is_some_and(|saved| {
                    saved.adsid() == developer.adsid()
                        && saved.team_id() == &team.team_id
                        && saved.xcode_gs_token() == developer.xcode_gs_token()
                })
            });
            if !verified || tx.is_closed() || developer.swipe_save_route().await.is_err() {
                let restored = if let Some(old) = prior {
                    previous.save_sync().is_ok()
                        && crate::commands::saved_accounts().await.is_ok_and(|a| {
                            a.selected_account().is_some_and(|saved| {
                                saved.adsid() == old.adsid()
                                    && saved.xcode_gs_token() == old.xcode_gs_token()
                            })
                        })
                } else {
                    let file = crate::commands::data_folder().join("accounts.vault");
                    std::fs::remove_file(&file).is_ok() && !file.exists()
                };
                return if restored && tx.is_closed() {
                    CANCEL
                } else {
                    STORE
                };
            }
            0
        });
        let _ = tx.unbounded_send(Msg::Finish(end));
    });
    Task::run(rx, |m| m)
}

#[derive(Default)]
struct Panel {
    email: String,
    password: Zeroizing<String>,
    code: Zeroizing<String>,
    reveal: bool,
    busy: bool,
    answers: Option<mpsc::Sender<Answer>>,
    sms: bool,
    phones: Vec<(u32, String)>,
    notice: Option<&'static str>,
    stopped: bool,
    can_go_back: bool,
}

impl Panel {
    fn update(&mut self, msg: Msg) -> Task<Msg> {
        match msg {
            Msg::Cancel => {
                self.answers = None;
                return iced::exit();
            }
            Msg::BackToInput if self.stopped && self.can_go_back && !self.busy => {
                // Only an explicitly requested new attempt may start after
                // the old worker has finished. Never replay a secret.
                let email = std::mem::take(&mut self.email);
                *self = Self {
                    email,
                    ..Self::default()
                };
                RESULT.store(CANCEL, Ordering::Relaxed);
                return operation::focus("password");
            }
            Msg::Finish(n) => {
                self.password = Default::default();
                self.code = Default::default();
                self.answers = None;
                self.busy = false;
                self.stopped = true;
                self.can_go_back = !matches!(n, 0 | LOCKED | CANCEL);
                self.phones.clear();
                self.sms = false;
                self.reveal = false;
                RESULT.store(n, Ordering::Relaxed);
                if n == 0 {
                    return iced::exit();
                }
                self.notice = Some(reason(n));
            }
            Msg::Prompt {
                sms,
                phones,
                refused,
            } if self.answers.is_some() => {
                self.password = Default::default();
                self.code = Default::default();
                self.sms = sms;
                self.phones = phones;
                self.busy = false;
                self.notice = refused.then_some("验证码未通过，请检查最新收到的验证码。");
                return operation::focus("code");
            }
            _ if self.busy || self.stopped => {}
            Msg::Email(s) => {
                self.email = s;
                self.notice = None;
            }
            Msg::Password(s) => {
                self.password = Zeroizing::new(s);
                self.notice = None;
            }
            Msg::Show(v) => self.reveal = v,
            Msg::Digits(s) => {
                self.code = Zeroizing::new(normalize_code(&s));
                self.notice = None;
            }
            Msg::Next if self.answers.is_none() => {
                let user = self.email.trim();
                if user.is_empty() || user.contains(char::is_whitespace) {
                    self.notice = Some("请输入 Apple 账户的登录邮箱或完整手机号。");
                    return operation::focus("email");
                }
                if self.password.is_empty() {
                    self.notice = Some("请输入 Apple 账户密码。");
                    return operation::focus("password");
                }
                let (tx, rx) = mpsc::channel();
                self.answers = Some(tx);
                self.busy = true;
                self.notice = None;
                self.reveal = false;
                return begin(user.to_owned(), std::mem::take(&mut self.password), rx);
            }
            Msg::Submit if self.code.len() == 6 => {
                self.answer(TwoFactorAction::SubmitCode(self.code.to_string()));
            }
            Msg::Sms(id) if self.phones.iter().any(|p| p.0 == id) => {
                self.answer(TwoFactorAction::SendSms(id))
            }
            _ => {}
        }
        Task::none()
    }

    fn answer(&mut self, a: TwoFactorAction) {
        if self.answers.as_ref().is_some_and(|t| t.send(Ok(a)).is_ok()) {
            self.busy = true;
            self.notice = None;
            self.code = Default::default();
        }
    }

    fn view(&self) -> Element<'_, Msg> {
        let muted = iced::color!(0x566171);
        let blue = iced::color!(0x1860cb);
        let small = |s: &'static str| text(s).size(14).color(muted);
        let heading = if self.stopped {
            "验证未完成"
        } else if self.busy {
            "正在验证"
        } else if self.answers.is_some() {
            "输入验证码"
        } else {
            "验证 Apple 账户"
        };
        let mut body = column![
            text("Sidelight   /   灵感库").size(15).color(blue),
            text(heading).size(26)
        ]
        .spacing(14);
        let mut actions = row![
            button(text(if self.stopped { "关闭" } else { "取消" }).size(15))
                .padding([10, 18])
                .style(button::secondary)
                .on_press(Msg::Cancel),
            Space::new().width(Fill)
        ]
        .spacing(10)
        .align_y(iced::Center);
        if self.stopped {
            if self.can_go_back {
                body = body.push(small("可以返回修改账户或密码。输入的密码和验证码已清空，只有你再次点击验证才会提交。"));
                actions = actions.push(
                    button(text("返回重新输入").size(15))
                        .padding([10, 20])
                        .on_press(Msg::BackToInput),
                );
            } else {
                body = body.push(small("本次验证已停止，未继续安装。"));
            }
        } else if self.busy {
            body=body.push(small("正在等待 Apple 回复，请保持联网。如果手机上出现登录请求，请先核对是否由本次操作发起。"));
        } else if self.answers.is_some() {
            body = body
                .push(small(if self.sms {
                    "请输入 Apple 通过短信发送的六位验证码。"
                } else {
                    "在受信任设备上确认本次登录后，请输入六位验证码。"
                }))
                .push(
                    text_input("六位验证码", &self.code)
                        .id("code")
                        .size(20)
                        .padding(12)
                        .on_input(Msg::Digits)
                        .on_submit(Msg::Submit),
                );
            if !self.sms {
                for (id, end) in self.phones.iter().take(3) {
                    body = body.push(
                        button(text(format!("改发短信至尾号 {end}")).size(14))
                            .style(button::text)
                            .on_press(Msg::Sms(*id)),
                    );
                }
            }
            actions = actions.push(
                button(text("确认验证").size(15))
                    .padding([10, 22])
                    .on_press_maybe((self.code.len() == 6).then_some(Msg::Submit)),
            );
        } else {
            body=body.push(small(if revalidating() { "请用原 Apple 账户重新验证。取消会保留原登录记录。" } else { "仅用于给自己的 iPhone 签名。建议使用专用测试账户。" }))
                .push(column![
                    text("Apple 账户").size(15),
                    text_input("优先使用登录邮箱",&self.email).id("email").size(16).padding(11).on_input(Msg::Email).on_submit(Msg::Next)
                ].spacing(6))
                .push(column![
                    text("账户密码").size(15),
                    row![
                        text_input("输入后会显示圆点",&self.password).id("password").size(16).padding(11).secure(!self.reveal).on_input(Msg::Password).on_submit(Msg::Next),
                        button(text(if self.reveal{"隐藏"}else{"显示"}).size(14)).style(button::text).on_press(Msg::Show(!self.reveal))
                    ].spacing(5).align_y(iced::Center)
                ].spacing(6))
                .push(small("此窗口由内置的 Sidelight 提供。验证会连接 Apple 和第三方验证服务。灵感库只接收验证结果，本机加密保存登录会话。"));
            actions = actions.push(
                button(text("继续验证").size(15))
                    .padding([10, 22])
                    .on_press(Msg::Next),
            );
        }
        if let Some(s) = self.notice {
            body = body.push(text(s).size(15).color(iced::color!(0xbc3028)))
        }
        container(column![body, Space::new().height(Fill), actions].spacing(8))
            .width(Fill)
            .height(Fill)
            .padding(28)
            .into()
    }
}

pub fn run() -> i32 {
    let _ = rustls::crypto::ring::default_provider().install_default();
    let gui = iced::application(
        || (Panel::default(), operation::focus("email")),
        Panel::update,
        Panel::view,
    )
    .title("Sidelight · 灵感库签名验证")
    .theme(|_: &Panel| iced::Theme::Light)
    .default_font(iced::Font::with_name(if cfg!(windows) {
        "Microsoft YaHei UI"
    } else {
        "PingFang SC"
    }))
    .window_size((464.0, 520.0))
    .resizable(false)
    .position(iced::window::Position::Centered);
    match gui.run() {
        Ok(()) => RESULT.load(Ordering::Relaxed),
        Err(_) => OTHER,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn revalidation_requires_the_original_identity_and_team() {
        let old = sidelight_store::GsaAccount::new(
            "owner@example.invalid".into(),
            "".into(),
            "owner".into(),
            "".into(),
            "team".into(),
        );
        assert!(matches_saved_account(
            &old,
            "OWNER@example.invalid",
            "owner",
            "team"
        ));
        for (email, user, team) in [
            ("other@example.invalid", "owner", "team"),
            ("owner@example.invalid", "other", "team"),
            ("owner@example.invalid", "owner", "other"),
            ("owner@example.invalid", "", "team"),
        ] {
            assert!(!matches_saved_account(&old, email, user, team));
        }
    }
    #[test]
    fn no_secrets_in_event_debug_output() {
        for m in [
            Msg::Email("SYNTHETIC".to_string()),
            Msg::Password("SYNTHETIC".to_string()),
            Msg::Digits("SYNTHETIC".to_string()),
        ] {
            assert!(!format!("{m:?}").contains("SYNTHETIC"));
        }
    }
    #[test]
    fn accepts_only_complete_codes_and_clears_the_prompt() {
        let (tx, rx) = mpsc::channel();
        let mut state = Panel {
            busy: true,
            answers: Some(tx),
            password: Zeroizing::new("fake".into()),
            ..Default::default()
        };
        let _ = state.update(Msg::Prompt {
            sms: false,
            phones: vec![(2, "42".into())],
            refused: false,
        });
        assert!(!state.busy && state.password.is_empty());
        let _ = state.update(Msg::Digits("１2 3-4".into()));
        let _ = state.update(Msg::Submit);
        assert!(rx.try_recv().is_err());
        let _ = state.update(Msg::Digits("１2 3-456".into()));
        let _ = state.update(Msg::Submit);
        assert!(matches!(rx.try_recv(),Ok(Ok(TwoFactorAction::SubmitCode(c))) if c=="123456"));
        assert!(state.busy && state.code.is_empty());
        let _ = state.update(Msg::Submit);
        assert!(rx.try_recv().is_err());
        let _ = state.update(Msg::Prompt {
            sms: false,
            phones: vec![(2, "42".into())],
            refused: true,
        });
        let _ = state.update(Msg::Sms(9));
        assert!(rx.try_recv().is_err());
        let _ = state.update(Msg::Sms(2));
        assert!(matches!(rx.try_recv(), Ok(Ok(TwoFactorAction::SendSms(2)))));
        let _ = state.update(Msg::Cancel);
        assert!(state.answers.is_none());
    }
    #[test]
    fn retry_is_explicit_and_returns_to_a_clean_form() {
        for error in [ACCOUNT, CODE, NETWORK, MISMATCH, EXTRA, OTHER, STORE] {
            let (tx, rx) = mpsc::channel();
            let mut state = Panel {
                email: "demo@example.invalid".into(),
                password: Zeroizing::new("sample".into()),
                code: Zeroizing::new("123456".into()),
                phones: vec![(1, "23".into())],
                answers: Some(tx),
                busy: true,
                sms: true,
                reveal: true,
                ..Default::default()
            };
            let _ = state.update(Msg::BackToInput);
            assert!(state.busy && state.answers.is_some());
            let _ = state.update(Msg::Finish(error));
            assert!(state.stopped && state.can_go_back && state.notice.is_some());
            assert!(state.phones.is_empty() && !state.sms && !state.reveal);
            assert!(matches!(
                rx.try_recv(),
                Err(mpsc::TryRecvError::Disconnected)
            ));
            let _ = state.update(Msg::Next);
            assert!(state.stopped && !state.busy);
            let _ = state.update(Msg::BackToInput);
            assert!(!state.stopped && !state.busy && !state.can_go_back && state.notice.is_none());
            assert_eq!(state.email, "demo@example.invalid");
            assert!(state.password.is_empty() && state.code.is_empty() && state.answers.is_none());
            let _ = state.update(Msg::Email("corrected@example.invalid".into()));
            let _ = state.update(Msg::Next);
            assert_eq!(state.email, "corrected@example.invalid");
            assert!(!state.busy && state.notice.is_some());
            let _ = state.update(Msg::Password("replacement".into()));
            assert!(state.notice.is_none() && !state.busy);
        }
    }
    #[test]
    fn locked_accounts_cannot_restart_in_the_window() {
        let mut state = Panel::default();
        let _ = state.update(Msg::Finish(LOCKED));
        let _ = state.update(Msg::BackToInput);
        assert!(state.stopped && !state.can_go_back && state.notice.is_some());
    }
    #[test]
    fn account_rejections_stop_and_show_specific_advice() {
        for e in [-20970, -22406] {
            assert_eq!(
                classify(&Error::AuthSrpWithMessage(e, String::new())),
                ACCOUNT
            );
        }
        assert_eq!(
            classify(&Error::AuthSrpWithMessage(-20209, String::new())),
            LOCKED
        );
        let mut state = Panel::default();
        let _ = state.update(Msg::Next);
        assert!(state.notice.is_some() && !state.busy);
        let _ = state.update(Msg::Password(" testing spaces ".into()));
        assert_eq!(state.password.as_str(), " testing spaces ");
        let _ = state.update(Msg::Finish(ACCOUNT));
        assert!(state.stopped && state.password.is_empty());
        assert!(state.notice.unwrap().contains("登录与安全性"));
    }
}
