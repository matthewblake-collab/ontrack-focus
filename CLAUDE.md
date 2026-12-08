# CLAUDE.md: OnTrack Focus (iOS)

SwiftUI + MVVM iOS app on Supabase. Bundle ID `com.blakeMatt.OnTrack`. Source in `OnTrack/`.

## Build and test
- Build (from this directory):
  `xcodebuild -scheme OnTrack -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' build 2>&1 | grep -E 'error:|BUILD (SUCCEEDED|FAILED)'`
- Unit tests: `bash scripts/test.sh` (the `OnTrackTests` target).
- 10-minute build timeout: if exceeded, stop and report the last 50 lines instead of retrying.
- UI edits: render the affected `#Preview` with `/capture` before committing. A compile is not a design check.

## Names that must not drift
- `AppGroup`, never `Group`. `AppSession`, never `Session`.
- Friend IDs are `String`, not `UUID`. Never call `.uuidString` on a friend ID.
- `Profile.displayName` maps to `display_name`.
- The background asset typo `backround_X` is intentional. Never rename it.
- Never rename existing models, files, DB columns or asset names without approval.

## SwiftUI traps
- Still `ObservableObject` (use `@StateObject` / `@ObservedObject`): `AppState`, `HabitViewModel`, `SupplementViewModel`,
  `ThemeManager`. Every other view model is `@Observable` (use `@State`).
- On text-input `onChange`, compare the new String value directly. A `@Published` Bool gate fires several times per
  keystroke (the autocomplete double-tap bug).
- `swipeActions` only works in `List`. Inside `LazyVStack` use `.contextMenu` or a manage sheet.
- "Unable to type-check expression": drop `@ViewBuilder` from the computed property and use an explicit `return`.
- Visual system is Aurora (`Views/Shared/Aurora.swift`). Use its tokens, never hard-coded colours: `Aurora.accent` (mint,
  primary actions, with `Aurora.accentInk` text on it), `Aurora.glassFill`/`glassStroke`, `Aurora.warn`, radii
  `radiusHero/Card/Tile`. Cards use `.glass(radius:)`. No photo backgrounds, no white cards, no old teal.
- Mint is a signal, not a surface: only the one main action on a screen, progress and "done". Switchers, selected chips,
  header buttons, row icons, labels and values are glass or white; filled avatars are blue (`glowBlue` to `glowNight`).
  No green surfaces: the backdrop is navy, a done tick is a mint check on a frosted disc, the tab bar selection is white.
  Full rule and the shared header parts (`AuroraTabHeader`, `AuroraTextTabs`): `.claude/rules/swiftui.md` "UI rules".
- Backdrops: `AuroraBackground()` sits once behind MainTabView. Child NavigationStacks and pushed screens add
  `.auroraNavigationBackground()`; sheets use `.presentationBackground { AuroraSheetBackground() }`. Never add
  `drawingGroup` or a GeometryReader frame to a backdrop (floating sheets leave a strip).
- Text fields use `.auroraField()`. Navigation rows use `AuroraNavRow`. Tab pages cross-fade with `auroraPage(isActive:)`.
- Buttons get `.buttonStyle(.pressable)`, except `List` rows (it shrinks the tap area and drops destructive red).
- `.task` already reruns on every appear; do not add a matching `.onAppear` fetch.
- Settings has no Appearance section. Aurora is dark only and `ThemeManager` is locked to it (it ignores saved choices).
  Never add a theme, accent or light/dark picker back.
- Text uses `.scaledFont(size:weight:design:)` so it follows the phone's text size. Icons, and numbers inside a fixed
  ring or disc, keep `.font(.system(size:))`. The app is capped at `.accessibility1` in `OnTrackApp`.
- A screen that loads from the server gets `.auroraRefreshable { await reload() }` (never plain `.refreshable`: its
  spinner is invisible with the nav bar hidden) and `.onReconnect { await reload() }`. Show `AuroraSkeletonList` only
  when loading AND empty, so a refresh never blanks a list that is already on screen.
- Every icon-only button needs an `.accessibilityLabel`. `List` rows with an icon use `AuroraRowLabel` (a plain `Label`
  paints its icon mint). Helpers live in `Views/Shared/AuroraHelpers.swift`.
- The simulator talks to the live Supabase project. Never blind-tap near Leave, Delete, Remove or Sign out while checking
  screens; wait for the screen to settle first.

## Supabase
- Read `SKILL_ontrack_rls_safety.md` before ANY policy or UUID change. Schema rules: `SCHEMA_RULES.md`.
- Habits queries filter on `created_by`, never `user_id`.
- DELETE under RLS: include every policy-relevant column in the filter.
- Typed decoding with `.execute().value`. Chain `.eq()` before `.select()`. Use `upsert(onConflict:)` where needed.
- `.from()` → `.rpc()`: decode into a small struct (e.g. `struct GroupLookup: Decodable { let id: UUID; let name: String }`),
  never into full models like `AppGroup` or `Friendship`, whose non-optional fields may be missing.
- Before reverting an RPC to `.from()`, check whether RLS blocks non-member access. If it does, the RPC is required: fix the
  decode struct, not the approach.
- Check the Supabase Swift SDK version in `Package.resolved` before writing query code; signatures change between versions.

## Release
- App Store Connect API key `9SJ6J5WR4U` (issuer `5b0f9937-7671-4ee9-a874-3097a137c780`), key file
  `~/.appstoreconnect/private_keys/AuthKey_9SJ6J5WR4U.p8`. Before any TestFlight or publishing work, check the Team ID,
  API key, `gh` auth and SSH keys exist.
