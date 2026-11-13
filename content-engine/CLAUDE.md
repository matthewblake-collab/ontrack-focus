# OnTrack Content Engine

Short-form social content pipeline for OnTrack Focus (iOS habit and fitness app, ontrack-focus.com, @ontrack_focus).
Research, ideate, script, film, post, analyse. Status, pillar weights and cadence live in Brain:
`~/Brain/02-projects/ontrack/CONTENT_ENGINE_PROJECT_HUB.md`.

## Where things are
- Skills: `skills/<name>/SKILL.md` (daily-content-researcher, content-ideator, content-scripter, post-content,
  shortform-analysis, competitor-analyst, morning-content-routine). Helpers: `lib/slack.sh`, `lib/elevenlabs.sh`,
  `lib/postbridge.sh`.
- Voice and audience: `reference/scripting-voice.md`, `reference/avatar.md`, `reference/hook-swipe-file.md`,
  `reference/viral-content-patterns.md`.
- Trap: `run-morning-routine.sh` and `skills/morning-content-routine/SKILL.md` still point at the old root
  `~/Desktop/OnTrack/OnTrack/content-engine` (gone). This repo, `~/code/OnTrack/content-engine`, is the engine root.

## Data
- Supabase project `wqkisslixduowewuaiae` (live, shared with the app).
- Pipeline: `content_ideas` (researched, ideated), `content_scripts` (scripted, published).
- Analytics: `content_posts`, `hook_performance`, `content_pillars`, `weekly_insights`. Input is CSV exports from Instagram
  and TikTok, parsed by the shortform-analysis skill.

## Brand voice
Motivating but not cringe. Real and direct. No hustle-bro energy. Speaks to people serious about self-improvement who hate
fake positivity.
- Punchy. Short sentences. No fluff.
- Talk like a smart friend who's done the work, not a coach selling a course.
- Use data and specifics over vague motivation.
- Occasionally self-aware and dry, never sarcastic.
- Never sound like a LinkedIn post.
- Never use: journey, grind, hustle, crush it, level up, game changer, let's go, smash it.

## Rules
1. Never lead with context. Always lead with the hook.
2. Every piece of content must have one clear thesis, not three ideas crammed together.
3. If a script doesn't pass the "would I actually watch this?" test, kill it.
4. Feature demos must be fast: show the result in the first 3 seconds, explain after.
5. Never trash competitors by name unless you're showing a genuine, specific difference.
6. User wins must be real. Never fabricate data or testimonials.
7. Every post must have a CTA, but the CTA is earned, not forced.
