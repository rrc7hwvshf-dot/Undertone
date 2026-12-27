# Undertone

A private writing studio and teleprompter for iPhone. Native Swift and SwiftUI, no account, no subscription, no server.

## What has and hasn't been checked

| Part | State |
|---|---|
| Engine: saving, recovery, drafts, search, diff, checks, AI pipeline, teleprompter timing, voice following, DOCX, backups | Compiled, with 48 automated tests passing (Swift 6.1, Linux) |
| Speed on a 62,000-word book | Opens in 2 ms, saves a chapter in 1 ms, slowest check about 1 second (PC, release build) |
| Interface code | Type-checked against hand-written stand-ins for Apple's frameworks. **Not yet compiled with Xcode, and never run on an iPhone or simulator** |
| Apple Intelligence, voice tracking, microphone, PDF export, Siri | Written from Apple's documentation, **not yet run** |
| Undertone Plus (downloadable model) | Written from the MLX 3.31.4 source, **not yet compiled** |

The first Xcode build may well report a few errors to fix. The `Report` file from the cloud build contains what's needed to fix them.

## Put it on your iPhone from Windows

You need iOS 26 or later, a free GitHub account, a free Apple Account, a USB cable and a Windows PC.

**Build it**

1. On GitHub, create a new repository. Public repositories get free Mac time without a limit; private ones use a monthly allowance. Only the app's code is there, never your stories.
2. Unzip this project. On the repository page choose *uploading an existing file* and drag in everything inside the `Undertone` folder, including `.github`. Commit to the `main` branch.
3. Open the **Actions** tab. *Build Undertone* starts by itself. When it finishes, download **Undertone-ipa** and unzip it to get `Undertone.ipa`. If it fails, download **Report** instead.

**Install it**

4. Install iTunes and iCloud from Apple's website (not the Microsoft Store versions), then Sideloadly from sideloadly.io.
5. Connect the iPhone, open Sideloadly, drop in `Undertone.ipa`, enter your Apple Account and press Start. Sideloadly is a third-party tool that signs in to Apple for you; a separate Apple Account just for this is a sensible precaution.
6. On the iPhone, open Settings, General, VPN & Device Management and trust your account. If asked, turn on Developer Mode under Privacy & Security.

With a free Apple Account the app stops opening after **7 days**. Repeat step 5 with the same account, *without deleting the app*, and your stories stay. Set a backup folder in Settings, Storage and backups, on day one.

## Put it on your iPhone from a Mac

Open `Undertone.xcodeproj` in Xcode 26 or later, choose your team under Signing & Capabilities, change the bundle identifier to something of your own, connect the iPhone and press Run. The same 7-day limit applies to free accounts.

## What it can cost

Nothing is required. Apple's Developer Program (99 US dollars a year) is optional: it extends 7 days to a year and is needed for TestFlight or the App Store.

## What's included

**Writing** Projects with one text or chapters; autosave under a second after you stop typing; crash recovery from backups, drafts and orphaned files; undo; find in chapter; search and replace across a story with single matches left out; reorder, duplicate, merge, split, rename, remove and restore chapters; bookmarks and notes that follow their passage; automatic and named drafts with comparison; focus mode; themes, typefaces, spacing, margins; goals, timer, streaks, statistics; templates; keyboard shortcuts.

**Checks without AI** Spelling, grammar and punctuation, stiff phrases, repeated words, rhythm, transitions, breath length, hard-to-say phrases, passages told twice, overused phrases, name spellings, eye and hair colour against your notes. The grammar and phrase rules are for English.

**AI on the phone** Improve, natural, grammar, dialogue, flow, pacing, repetition, ten rewrite styles with adjustable strength, continue, chapter summaries, whole-story read-through, explanations.

**Safeguards** Nothing is applied without a review screen. Each change can be accepted or rejected. A draft is saved first, and Undo works after. Parts the model skipped, refused or garbled are left as written and reported. Remarks quoting text that isn't in your story are thrown away.

**Reading aloud** Scroll, word, line and paragraph modes; pace, speed, lead time, lines kept, reading line position, countdown, mirror; voice following with sensitivity and pause detection; drag to move, pinch to resize; keyboard and page-turner remotes; separate narration copy with your own markers.

**Files** Import TXT, Markdown, DOCX, RTF. Export PDF, DOCX, Markdown, TXT, or a full backup (a ZIP with plain text inside). Daily local backups, visible in Files. Optional copy to any iCloud Drive folder.

## Left out or limited

- **Live iCloud sync.** Apple only allows it with a paid developer membership. Backups to an iCloud Drive folder work without one.
- **Home Screen widget.** It needs a second signed component that often breaks free installs. The Action button, Siri, Shortcuts and holding the app icon do the same job.
- **AI quality.** Apple's model is small. It is good for light edits and weak at subtle plot reasoning. It reads long stories in parts and can miss things.
- **Voice following** handles stumbles, misheard words and skipped sentences in tests with simulated speech. Real microphones, music and accents are untested. Timed reading always works.
- **Volume-button remotes** can't control iPhone apps. Remotes that act as keyboards can.
- **Pasted text over 400 words** isn't counted toward the daily goal.

## Undertone Plus

Adds a downloadable model (Qwen 3.5 2B or 4B, Apache 2.0) through Apple's MLX. In GitHub Actions choose *Run workflow* and *plus*. Get the standard version working first. The 4B model needs about 3 GB of memory, so iOS may close the app; the 2B model is safer on an iPhone 16 Pro.

## How it's organised

    Packages/UndertoneCore   Engine and tests. No interface code.
      Text                   words, sentences, diff, search
      Storage                library, atomic files, drafts, trash, backups
      Intelligence           checks, continuity, AI pipeline
      Reading                markers, script timing, clock, voice follower
      Files                  ZIP, DOCX, Markdown
    App                      SwiftUI screens and Apple services
    UITests                  a walk through the app that keeps screenshots
    project.yml              XcodeGen source for the .xcodeproj

To add another model, conform to `TextModel` (one method) and return it from `AIService.model()`.

**Licences** The standard version contains no third-party code. Plus uses mlx-swift and mlx-swift-lm (MIT) and swift-transformers (Apache 2.0). Fonts and icons are Apple's system ones.
