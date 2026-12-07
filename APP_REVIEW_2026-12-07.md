# OnTrack Focus: critical review, 7 December 2026

Asked for: be ultra critical about everything. What to change, what to add, what code has aged since April.

How this was checked: the code in this repo, the live Supabase project (counts only, no personal data read), Supabase's own security and speed checks, and current Apple and Supabase docs. Not checked: PostHog (which screens people use), Sentry (crashes), App Store ratings. Those need connecting.

## The short version

The code is in better shape than the product. The two biggest problems are not code problems:

1. **Almost nobody is using the app.** 45 sign-ups ever. 37 of them came in April. The last new sign-up was September. In the last 30 days, 3 people logged anything.
2. **The live data has no safety net.** No backups, no test copy, and deleting one row wipes everything linked to it. That is how 98 Savages was lost.

Fix the safety net first (cheap, fast). Then decide what the app is for. Only then modernise code or add features.

## 1. Fix now: things that can hurt you

| # | Problem | Why it matters | Fix |
|---|---|---|---|
| 1 | No backups. Supabase is on the Free plan. | Lost data is gone for good. Free projects also pause after a week with no activity. | Supabase Pro, US$25 a month: daily backups kept 7 days, never pauses. |
| 2 | Deleting really deletes. 38 links cascade from groups and profiles, and nothing is "soft deleted". | One bad delete removes sessions, attendance, RSVPs, chat and habits in one go. | Mark groups as deleted and hide them, instead of wiping. Needs your yes (new column). |
| 3 | No test database. The simulator and every test use live data. | Every test tap is a risk to real users' data. | A second free Supabase project for development. Debug builds point there. |
| 4 | No way to report or block anyone in chat, comments or the feed. Zero code for it. | Apple requires this for any app with user content (guideline 1.2, tightened again October 2026). 1.6.1 could be rejected for it. | Report and Block on messages, comments and profiles, plus a contact address. |
| 5 | The AI insight function accepts any prompt from any signed-in user, with no limit. | Sign-up is open, so anyone can make an account and use your paid Claude key for free. | Build the prompt on the server, cap calls per user per day. It also runs an old model (`claude-sonnet-4-6`); update it. |
| 6 | Face ID login saves the real email and password on the phone. | Face ID is only a screen in front of it. The stored password is not locked by Face ID itself. | Keep the normal Supabase session and use Face ID only to unlock the app. Then no password is stored at all. |
| 7 | "OnTrack Premium … Upgrade" is live in the app and ends in "coming soon". | A dead-end button. Apple treats placeholders as an incomplete app (guideline 2.1). | Hide it until billing works. When it does, it must be Apple in-app purchase. |
| 8 | Sign in with Apple needs a real-phone test. | 23 of 45 accounts use it. The rules file says its key expires about October 2026, and the last Apple sign-in on record is 31 July. It may be fine (sessions last a long time), but nobody has checked. | Sign out and back in with Apple on a real phone. |
| 9 | Deleting an account does not tell Apple to cut the link. | Apple requires this for apps that offer Sign in with Apple. | Add the revoke step to account deletion. |
| 10 | 13 server functions can be called by people who are not signed in. | Low harm today. One lets anyone create a "friend request from Matt" to any user. | Remove public access. About 10 minutes. Also switch on leaked-password protection. |
| 11 | The app has no privacy manifest of its own. | Apple expects apps to declare why they use certain phone features (the app uses saved settings 85 times). | Add the file. Small. |
| 12 | Peptide dosing content. The library has 68 supplement and peptide entries with dosing, including research peptides (LL-37, SS-31, FOXO4). | The biggest App Review and legal risk in the app. Disclaimers exist, but the planned "PEDs module" would raise the risk. | Get advice from someone who knows Australian therapeutic-goods advertising rules before building more. This is not legal advice. |

## 2. The product: the harder truth

**The numbers**

- Sign-ups by month: March 2, April 37, May 2, June 2, July 1, September 1. Nothing since.
- Logged anything at least once: 40 of 45. People do try it.
- Logged anything in the last 90 days: 5. Last 30 days: 3.
- Push notifications switched on: 13 of 45.

Caveat: "logged anything" counts check-ins, habits, supplements, Apple Health sync and quick logs. People who only used group sessions are not counted, and their history went with 98 Savages. PostHog would settle the true number.

**What this says**

People try the app and do not come back. More features will not fix that. The app is at least five apps in one: group training, habits, supplements, wellbeing check-in and a friends feed, plus a knowledge library, challenges, cycle tracking, blood markers, protocols, a coach dashboard and AI insights. That is 60 database tables for 45 users.

**What is used and what is not**

| Used | Barely or never used |
|---|---|
| Supplement logs: 860 | Challenges: 0 (2 ever made) |
| Daily check-ins: 459 | Group chat: 2 messages ever |
| Habit logs: 250 | Comments: 7 ever |
| Apple Health sync: 1,500 rows | Cheers: 1. Feed likes: 7 |
| Group sessions: 335 made, 231 RSVPs, 212 attendance marks (mostly one group) | Body metrics, health journal, streak freezes: 0 |

**What I would do**

1. Pick one job for the app. The data points to two candidates: "keep a training group accountable" (sessions, RSVP, attendance) or "my stack and my readiness" (supplements, check-in, health). Make one the front door.
2. Hide what is not used: challenges, cheers, comments, and possibly the feed. Hide, do not delete.
3. Do not build the paywall yet. With 3 active users there is nobody to sell to. Retention comes first.
4. Measure the first week. Only 6 events are tracked and no screens. You cannot see where new people give up.
5. Ask for notifications at a better moment. 13 of 45 said yes. Reminders are the main way a habit app brings people back.

## 3. Features worth adding

Only ones that help people come back, in order:

1. **Report and block.** Required (see 1.4).
2. **Pull to refresh.** It does not exist anywhere in the app.
3. **Work without signal.** Tick a habit or supplement offline and sync later. Today there is no handling of a lost connection at all.
4. **Tick things off without opening the app.** Home-screen widget buttons and Siri. This is your existing Voice and Quick-Log plan, and it is the one iOS 27 change that matters here: the new Siri talks to apps through this system (App Intents). The current widgets only display; they cannot be tapped to log.
5. **A weekly summary.** One notification: "your week". A reason to return.
6. **Live Activity on session day.** A countdown and who is in, on the lock screen. Only if groups become the focus.
7. **On-device AI for insights.** Apple's built-in model (iOS 26 and later, newer phones only) is free and private. It could replace the Claude call for simple insights.

Not yet: Apple Watch app, more languages.

## 4. Code: what has aged since April

Good news first: little has rotted. The Supabase library is on the latest release (2.55.8), and the app builds with the current Xcode 27.

| Area | Finding | Change |
|---|---|---|
| Tests | 106 tests, all on health sync and sleep. None on groups, sessions, habits or supplements, where the delete bug lived. The UI tests are empty templates. Nothing runs tests automatically. | Tests for group, session and habit logic. Run them on every commit. |
| Silent failures | 123 `print` lines ship in the live app, there is no proper logging, and 54 places swallow errors with `try?`. | Real logging, and send caught errors to Sentry so failures are visible. |
| Old and new patterns mixed | 4 older-style view models remain beside 32 newer ones. This is the "never mix" trap in the rules. | Move the last 4 across and the trap disappears. |
| Old navigation | 5 uses of `NavigationView`, which Apple has retired. | Swap to `NavigationStack`. |
| Minimum iOS | Still 17.6. iOS 27 is out. | Raise to 18. Costs nothing with this user base and unlocks newer tools. |
| Swift version | Still Swift 5 mode. | Move to Swift 6 mode later. Not urgent. |
| Giant files | 4 files over 1,000 lines. `ProgressView` also shares its name with Apple's own `ProgressView`. | Split when next touched. Rename with your approval. |
| Accessibility | 243 fixed text sizes ignore the user's text-size setting. Only 26 VoiceOver labels in 149 files. | Use scalable text styles. Label icon buttons. |
| Database speed | Supabase flags 106 access rules written the slow way, 49 missing indexes and 19 duplicate rules. | One batch fix. Invisible at 45 users, matters with growth. |
| Database location | Hosted in Seoul. Users are in Australia. | Move to Sydney only if you are rebuilding the project anyway. |
| Mixed database | The marketing engine (social metrics, Meta tokens, blog) shares the app's database. | Separate it. A leak or bug there sits next to users' health data. |
| Code not in the repo | 4 server functions exist only on Supabase: `ai-insight`, `dashboard-proxy`, `blog-post-notify`, `meta-token-refresh`. | Pull them into git. |
| Hard-coded ID | Your user ID is written into the app for the welcome friend request. | Move it to the server. |
| Library updates | Sentry is on version 8; version 9 is out. Supabase version 3 is in early testing. | Update Sentry. Do not move to Supabase 3 yet. |

Well built and worth keeping as the pattern: the health export function (tight security, no data in logs) and the Aurora design system.

## 5. Order of work

1. **This week:** Supabase Pro, soft delete, a development database, report and block, lock the AI function, hide the Premium button, close public function access, test Sign in with Apple.
2. **Next:** decide the one job, add first-week tracking, hide unused features.
3. **Then:** tests and automatic test runs, the Face ID rework, proper logging.
4. **Later:** widget buttons and Siri, iOS 18 minimum, Swift 6.

## What I could not see

- Which screens people open and where new users stop (PostHog).
- What crashes on real phones (Sentry).
- App Store ratings and reviews.
- The App Store privacy label, which should list health data.
