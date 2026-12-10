---
paths: ["**/*.swift"]
---

## App Architecture
- SwiftUI + MVVM + Supabase
- Entry point: `OnTrackApp.swift`
- Root flow: LaunchScreenView → ContentView → OnboardingView (if needed) → MainTabView (if authed)

## Observable pattern rules
Two observable patterns exist and must not be mixed.

### `@Observable`
- Used for newer view models: `GroupViewModel`, `SessionViewModel`, `AttendanceViewModel`, `FriendsViewModel`, `GroupStatusVM`, `FeedViewModel`
- `NetworkMonitor.shared` is also `@Observable`: read `NetworkMonitor.shared.isOnline` straight from a view body, no wrapper
- Instantiate with `@State` in views

### `ObservableObject` / `@Published`
- Used for legacy/shared state: `AppState`, `HabitViewModel`, `SupplementViewModel`, `AuthViewModel`
- Instantiate with `@StateObject` or `@ObservedObject`

## SwiftUI global patterns
- `swipeActions` requires `List`. Inside `LazyVStack` use `.contextMenu` or a manage sheet instead.
- For `onChange` handlers on text inputs, compare the new String value directly. Do NOT use a `@Published` Bool flag as a gate — `@Published` fires multiple times per keystroke and causes timing bugs (autocomplete double-tap pattern).
- For "unable to type-check expression" compile errors, remove `@ViewBuilder` from the computed property and use an explicit `return` — the DailyActionsView extraction pattern already does this.

## Naming rules
- Use `AppGroup`, never `Group`
- Use `AppSession`, never `Session`
- Friend IDs are `String`, not `UUID`
- Never call `.uuidString` on friend IDs
- `Profile.displayName` maps to `display_name`
- Do not rename the intentional background asset typo `backround_X`

## UI rules
- Aurora is the visual system (`Views/Shared/Aurora.swift`); CLAUDE.md "SwiftUI traps" lists its tokens and patterns.
- Use Aurora tokens, never hard-coded colours. Data colours with meaning (gold/silver/bronze, readiness factors, cycle
  phases) may stay as they are.
- No photo backgrounds, no `themeManager.currentBackgroundImage`, no white-card UI.
- **Mint is a signal, not a surface (Matt, 2026-12-08).** `Aurora.accent` is only for the one main action on a screen,
  progress, and "done". Switchers, filters, selected chips, header buttons, row icons, labels and values are glass or
  white (`Color.white.opacity(0.2)` when selected, `Aurora.text` / `Aurora.textSecondary`). Filled avatars and your own
  chat bubble are blue (`Aurora.glowBlue` to `Aurora.glowNight`). Chart lines, rings, readiness tiers, cycle phases and
  good/warn colours keep their meaning.
- **No green surfaces at all (Matt, second pass 2026-12-08, "way too much green").** The backdrop has no green
  (`Aurora.base` is navy, the bottom glow is `glowNight`). A done tick is a mint check on a frosted disc (`AuroraTick`),
  never a solid mint disc. The tab bar selection is white (`tabs.tint(Aurora.text)`; each page re-tints
  `Aurora.accent`). Chart area fills are neutral white; only the line is mint. Session cards (`RSVPPickerView`) stay
  glass in every state: the glyph carries the colour, never the border or the disc. The Quick Log button has a
  neutral shadow, no mint glow. Do not add green back to any of these.
- A `Menu` in a header gets `.tint(Aurora.text)`, or the system paints its item icons mint.
- Tab headers use `AuroraTabHeader(eyebrow:title:trailing:)`. A second-level switch under a frosted `AuroraSegmented`
  uses `AuroraTextTabs` (quiet text with an underline). The add button is `AuroraAddLabel` (glass, not mint).
- Every sheet and pushed screen sits on `AuroraBackground()`. No `Color.black` or `Color(.system…)` backdrops, no
  `.roundedBorder` fields (use `.auroraField()`).

## Loading, offline and text size (added 2026-12-08, all in `Views/Shared/AuroraHelpers.swift`)
- **Pull to refresh:** `.auroraRefreshable { await reload() }` on the `ScrollView` or `List`. It wraps `.refreshable`,
  draws its own spinner (the system one is hidden with the nav bar) and runs the work in its own `Task` so a redraw
  cannot cancel the request. Home passes `spinnerTop: 70` because its scroll view runs under the status bar. Give each
  screen one `reload()` and call it from `.task`, `.auroraRefreshable` and `.onReconnect`.
- **Placeholders:** `AuroraSkeletonList(count:height:)` or `AuroraSkeletonCard`, never a bare spinner on a list. Gate it
  on `isLoading && items.isEmpty` (or a `hasLoaded` flag, as `InsightsViewModel` and Home's `hasLoadedOnce` do). A
  placeholder must be the same size and inset as the real thing so nothing jumps.
- **Offline:** `NetworkMonitor.shared.isOnline` (`@Observable` singleton in `Core/NetworkMonitor.swift`, 2 s wait before
  it reports offline). `MainTabView` shows `AuroraOfflineBanner` as its own full-width layer; do not hang it off a
  narrow view. `.onReconnect { }` reruns a screen's `reload()` when the connection comes back. Simulator test:
  launch with `-forceOffline YES` (DEBUG only).
- **Text size:** `.scaledFont(size:weight:design:)` for all text (same look at the default size, grows with the phone
  setting). Keep `.font(.system(size:))` for SF Symbol icons and for numbers inside a fixed ring, disc or avatar.
  Avatar letters are pinned with `.dynamicTypeSize(.large)`; the Wellbeing chart cards stop at `.xLarge`; the whole app
  stops at `.accessibility1` (`OnTrackApp`).
- **Screen reader:** every icon-only `Button`, `Menu` or `NavigationLink` gets `.accessibilityLabel("…")` saying what it
  does ("Add a session", not "plus").
- **List rows:** `AuroraRowLabel(title:systemImage:destructive:)`, not `Label`, so the icon is quiet white (red on a
  destructive row) instead of mint.
- **Settings:** no Appearance section. `ThemeManager` always starts on `.teal` + `.dark`; `AppTheme` stays only so the
  files that read `themeManager.currentTheme` still compile. Version and build on the About rows come from the bundle.
- **Widget:** `OnTrackWidget/OnTrackWidget.swift` cannot see `Aurora.swift`, so it carries its own copy of the colours
  in `WidgetAurora`. Keep the two in step. Same rule there: navy backdrop, the ring is the only colour.

## Onboarding & tooltip systems
Two distinct systems — do not confuse them.

### Screen-level onboarding overlays (`OnboardingTooltip.swift`)
- Full-screen dimmed overlay with icon, title, message, and "Got it" button
- Applied to NavigationStack-level views via `.onboardingTooltip(screen:title:message:icon:)`
- Tracks via `OnboardingManager.shared` using `onboarding_seen_<screen>` keys
- Applied in two places today: `SocialView` (screen `groups`) and `MentalHealthView` (screen `mentalhealth`)

### Button-level tooltips (`ButtonTooltip.swift`)
- Small popover card with triangle arrow pointing at the target button
- Applied to any view via `.buttonTooltip(key:title:message:direction:)`
- `direction`: `.above` / `.below` / `.trailing` — controls which side the card appears
- Tracks via `UserDefaults` directly using `tooltip_seen_<id>` keys
- Dim: `Color.black.opacity(0.4).ignoresSafeArea()` — fills the full screen
- Card position uses local button size only (`geo.size` from GeometryReader inside overlay); `UIScreen.main.bounds.width` used for x clamping
- Arrow: 12×8pt triangle `TooltipArrow` shape (now `internal`, not `private`) above (`.below`) or below (`.above`) the card body
- **Placement rule:** Apply `.buttonTooltip` to the outermost container (ZStack or NavigationStack-level view), never to a button inside a ScrollView or toolbar — overlays on inner views are clipped by scroll content and UIKit nav bars
- For toolbar buttons specifically, use an inline `@State + .onAppear + .overlay` pattern on the NavigationStack's VStack instead of `.buttonTooltip` directly
- Do NOT apply `.buttonTooltip` directly to a `Menu` — apply it to the containing HStack/VStack instead
- Not applied anywhere at present (checked 2026-12-08). The modifier still exists for future use.

## Key feature behaviours
- Daily check-in asks only how you feel: wellbeing, mood, stress (`DailyCheckInView`). It opens from the "Daily check-in" card, the first card on `MentalHealthView` (mint "Start"; once done it shows today's three scores and a glass "Update"), and from the "Log today's check-in" row inside `CheckInInsightsView` (reached by the "Trends" row). The card reads today's row itself and never flips to done on a failed read. `DailyCheckInViewModel.submit()` still writes `checkin_completed_date`.
- Sleep and energy on `daily_checkins` are NOT self-reported: `Core/HealthCheckInAutofill.swift` fills them from Apple Health (sleep hours for the night you woke from; energy from the day's active calories, else exercise minutes, else steps, finished days only). It runs after each accepted Health sync flush and on app foreground. Days before its first run for a user are only topped up where empty, never replaced.
- Both writers upsert ONLY their own columns (`onConflict: "user_id,checkin_date"`). Never add `sleep`/`energy` to the check-in payload, never send a null, or one writer wipes the other.
- Any of `sleep`, `energy`, `wellbeing`, `mood`, `stress` can be null on a row. Decode them as `Int?` and skip gaps in graphs; a non-optional field makes the whole fetch fail, and `?? 0` draws a false zero.
- Sleep from several writers is merged the way Apple Health does it (`priorityMergedAsleepSeconds`): the top source wherever it recorded asleep or awake, lower sources only fill its gaps, never summed. Keeping only the top source showed 3.5 h for a ~7 h night (2026-12-10).
- A sleep sample counts towards the wake-up day (`HealthDay.sleepDay`, 6pm cutover). The `health_metrics` upload (`sleepDailyRows`) uses the same nights and merge (`priorityMergedStageMinutes`), and reads 6 hours before its window (`HealthDay.sleepNights`) so the first night is never cut in half.
- `GroupViewModel` fetches next upcoming session per group into `nextSessions: [UUID: AppSession]` — fetched alongside the member lists inside `fetchGroups()` (`async let`), displayed as "Session today/tomorrow/in N days" in `GroupListView` group cards
- On onboarding completion, an auto friend request is sent from Matt's user ID (`d4513d7c-0acc-4917-83b3-cb350a09a5f7`) to every new user — skipped if the new user IS Matt
- `FeedView` empty state shows "Share Friend Code" and "Invite via Messages" CTAs — `FriendCodeSheet` is presented from `FeedView` with the 6-character code from `friend_codes` (`FriendsViewModel.friendCode`). The friend code is never the user's UUID. `ProfileView` shows the same code under the name (read only, tap to copy)
- `GroupDetailView` leave/delete: the Leave button is disabled until members load (`membersLoaded`). `leaveGroup()` never deletes. A sole admin gets a "Delete <name>?" confirmation; deleting always goes through that alert. (An empty unloaded list once read as "sole member" and deleted a live group, 2026-12-06.)

## Auth features
- **Sign in with Apple** — uses Supabase Apple provider. Services ID: `com.blakeMatt.OnTrack.siwa`. JWT key expires ~Oct 2026. Implemented in `AuthViewModel.signInWithApple()` via `OpenIDConnectCredentials`. On first sign-in, inserts a `profiles` row using Apple's `fullName` credential (only provided on first auth). `SignInView` and `SignUpView` both show a `SignInWithAppleButton`.
- **Face ID / Touch ID app lock** — `BiometricAuthManager` (singleton, `@MainActor`) in `Core/BiometricAuthManager.swift`. No password is stored: the lock sits in front of the Supabase session the SDK already keeps. `purgeLegacyCredentials()` deletes the email and password that versions up to 1.6.1 kept in the Keychain (service `com.blakeMatt.OnTrack`, account `userCredentials`); never store credentials again. `NSFaceIDUsageDescription` must be set in `Info.plist`. Enrollment prompt is shown once per device (gated by `biometric_prompt_shown`), triggered by the `.biometricEnrollmentNeeded` notification posted from `AuthViewModel` after sign-in and received by `ContentView`, which owns `BiometricEnrollmentSheet`. On launch `ContentView.lockIfEnabled()` shows `AppLockView` when the lock is on and someone is signed in; `authenticate()` uses `.deviceOwnerAuthentication`, so the phone passcode is the fallback. "Sign in with password instead" signs out (`AuthViewModel.signOutFromLock`). The on/off switch is in Settings > Privacy. There is no Face ID button on `SignInView`.

## DailyActionsView row rendering
- Uses `ScrollView { LazyVStack(spacing: 8) { } .padding(.horizontal, 16) }` — NOT a `List`. Do not reintroduce `List`.
- `listRowBackground`, `listRowSeparator`, `listRowInsets` are List-only modifiers — do not use them here
- Habit rows use `.contextMenu { }` for Archive action (not `.swipeActions` — those require `List`)
- Each row has `.id(item.id)` so `ScrollViewReader.scrollTo()` works for the "Complete Now" button
- All rows come from ONE `ForEach(homeEntries)` ("Still to do", then a collapsible "Done" group). Two sibling `ForEach`s sharing row ids in a `LazyVStack` keep stale row looks.
- `HabitRowView` background order: `.padding(.vertical, 6)` → `.background(RoundedRectangle...)` — no outer `.padding(.horizontal)` since `LazyVStack` provides the 16pt screen-edge gap
- `DailySupplementRowView` background order: `.padding(.horizontal, 16).padding(.vertical, 6)` → `.background(RoundedRectangle...)` — internal content padding, card fills `LazyVStack` width

## App structure rules
- Main tabs (`MainTabView`), in order:
  1. Home (`DailyActionsView`)
  2. Social (`SocialView`)
  3. Quick Log, the round `+` button (not a page)
  4. Wellbeing (`MentalHealthView`)
  5. Supps (`SupplementsView`)
- `SocialView` owns the Social header, the Groups / Friends switch, the ONE `NavigationStack` for both pages, the create/join/friend-code/scan sheet state and the `groups` onboarding overlay. `GroupListView` and `FriendsTabView` take that state as bindings and must not add their own `NavigationStack`: a pushed group or friend profile has to cover the Social header.
- Notifications is NOT a tab — it is presented as a sheet via a bell button in the header of each tab
- Profile is a sheet from a header button, not a tab
- Supplements is a full tab — do not present it as a sheet. Internal sub-tabs are: Protocol / My Stack / Stock (formerly Today / My Stack / Stock). "Today" tab was removed — supplements in DailyActionsView are driven by `inProtocol = true` supplements only. The header is title, bell, a "more" menu (Import a stack, Dose calculator) and the add button; the Knowledge library is a row under the protocol list, not a banner on top.
- Friends is a page inside Social with three text tabs: Feed / People / Requests
- `DailyCheckInViewModel` is lifted and reused, not recreated on every sheet open — defined inside `Views/Shared/DailyCheckInView.swift`, not a standalone file
- `OnboardingView` is at `Views/Auth/OnboardingView.swift`, not `Views/Onboarding/`

## Crash reporting
- Sentry (sentry-cocoa 8.58.1) via SPM. DSN stored as `SentryDSN` key in Info.plist, read at runtime
- Active in Release builds only — wrapped in `#if !DEBUG` guard in `AppDelegate.application(_:didFinishLaunchingWithOptions:)`
- Tracing/profiling fully disabled — crash reporting + breadcrumbs only
- `beforeSend` drops cancellations (Swift `CancellationError`, `NSURLErrorCancelled` -999): they are normal when a screen closes or refreshes mid-load. Added 2026-12-08 after the "escalating" APPLE-IOS-7 alert. Do not remove
- User tagging: `SentrySDK.setUser(User(userId:))` after profile fetch in `AppState.fetchProfile`. Cleared via `setUser(nil)` in `signOut()`. User ID only — never email or display name
- Sentry dashboard: https://ontrack-focus.sentry.io

## Product analytics
- PostHog (posthog-ios 3.55.0) via SPM. `PostHogAPIKey` + `PostHogHost` in Info.plist, read at runtime
- US cloud: host `https://us.i.posthog.com`, project 390657
- Active in Release builds only — wrapped in `#if !DEBUG` in AppDelegate, called via `Task { @MainActor in … }` because AppDelegate callback is not MainActor-isolated
- No Session Replay, no autocapture beyond standard app lifecycle events
- User identification via `AnalyticsManager.shared.identify(userId:)` after profile fetch in `AppState.fetchProfile`. Cleared via `reset()` in `signOut()`. User ID only — never email or display name
- 6 events currently wired:
  - `app_open` — AppDelegate launch
  - `onboarding_completed` — AppState.completeOnboarding()
  - `group_created` — GroupViewModel createGroup success
  - `session_rsvp` — RSVPViewModel setRSVP success, includes status property
  - `habit_logged` — HabitViewModel.toggleHabit insert-success branch only (increment/decrement of same-day reps intentionally not tracked)
  - `checkin_submitted` — DailyCheckInView submit success
- Opt-out: toggle in SettingsView Privacy section. `analytics_opt_out` UserDefaults key. When on, all AnalyticsManager methods no-op and PostHog SDK calls `optOut()`
- Manager file: `Core/AnalyticsManager.swift` — singleton `static let shared`, `@MainActor`
- Dashboard: https://us.posthog.com/project/390657

## Build and call-site rules
- After every Swift/SwiftUI code edit, run a build to verify compilation before moving to the next task. Never batch multiple edits without an intermediate build check.
- When refactoring any ViewModel property or function signature, grep the entire project for all usages before reporting done — missed call sites are a recurring issue
