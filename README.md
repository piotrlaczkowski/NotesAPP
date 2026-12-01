# NotesApp

A personal research library for macOS and iPhone. Share a paper, post, repository, or selected text into NotesApp. The link or note saves immediately. When the source is readable, NotesApp extracts text and metadata. Optional Gemini briefs explain the main contribution, evidence, applications and reasons to revisit it.

**[Browse the live research wiki](https://github.com/piotrlaczkowski/LibrarianAPP/blob/main/wiki/library/index.md)** · **[Library workflows](https://github.com/piotrlaczkowski/LibrarianAPP/actions)**

## Everyday use

- Choose **NotesApp** in an iPhone share sheet or **Save to NotesApp** in the Mac share menu. On iPhone, open NotesApp to import queued shares. On Mac, the extension hands the capture to the app in the background. **Capture** also accepts a web link with an annotation or a standalone note.
- Search titles, source text, annotations, contributions and evidence from **Library**. Results highlight matching words and show the field where they were found. Use quotes for a phrase, or search for `#hive` or `#"language models"`. **Tags** combines several tags, **Type** narrows the source kind, and **Sort** offers relevance, newest or title order. Use the source-type shelf or tap a tag on a card to filter the library. **Resume reading** reopens the most recent source on this device. Open a source for its **Overview**, **Evidence**, and **My notes**. The Evidence section includes reported measurements, limitations, citations, and saved source text. Select a topic chip to explore the graph. Use **Research** to rank evidence, generate a cited answer with Gemini, and save that answer back into the library.
- Browse color-coded cards or switch to the compact list. Tap the pin on a card to save it to **Pinned reading** on both devices. A long press or right-click offers **Share citation** for links. The layout preference is local to each device. Card motion follows the system’s Reduce Motion setting.
- Open any source and choose **Re-evaluate with AI** to refresh the original and compare **Suggested** with **Current**. For an arXiv abstract the app tries the full PDF. If a link is unavailable, the review can use the saved text. **Apply brief** saves the new extraction, contribution, evidence, limitations and tags. Your annotation and personal tags carry forward. The GitHub wiki publishes the reviewed findings along with their source.
- On Mac, **⌘N** captures a source, **⌘F** searches, **⌘2** opens the topic graph and **⌘3** opens research. Archived sources can be restored from **Library → Library options → Show archive**.

## Visual notebooks and the knowledge graph

Open **Visual notebook** on a paper card or in its reader. **Briefing** leads with the main finding and highlights a reported measurement alongside the original evidence. **Concept map** connects the paper’s vocabulary and traces the question, approach and result. Choose the **Daylight**, **Midnight** or **Clay** palette in the notebook or Settings. Older papers use sentences from their saved abstract. **Re-evaluate with AI** can add a more detailed guide with comparisons, practical experiments and open questions. Compare the suggestion before saving.

**Settings → Visual notebooks** controls visibility and whether notebooks cover papers or every source. **Generate PNG** renders the current design offline. **Share PNG** exports it. **Prepare offline notebooks** renders the collection locally. **Illustrate with Gemini** sends the current paper brief to the configured image model when you request it. Open the **Briefing** layout to see the drawing. Drawings stay on that device, and a source edit that changes the brief calls for a new illustration. On Mac, **Show saved notebook images** opens the persistent folder in Application Support.

Open **Topic graph** or **Explore connections** in a source. The map shows every recorded relationship in the current selection. The explorer distinguishes saved citations, explicit links and identifiers, shared topics, and similar wording. Colors group sources by the strength of their connections. Tap a community to filter the map or select a source to see why each neighbor is linked. Drag nodes and the edges respond, pan the background, and pinch or use the zoom controls. **Fit graph** brings all visible nodes and their labels back into view. **Focus on neighbors** isolates the local network. The source list offers the same navigation with VoiceOver or keyboard. Graph movement respects Reduce Motion.

## Tags, projects and scheduled research

Add tags such as `hive` when you capture a link, or edit the tags on an existing source. Use the **Tags** filter in Library. In **Projects**, choose **New project** and add the tags it should collect. A custom research question is optional. **Make project** in the topic graph starts a collection from the selected tag. Capturing inside a project fills in its tags. An open project shows pending research requests and checks for new findings when automatic sync is on.

A project can run on demand, daily, weekly, or monthly. **Run deep dive** sends a request through your configured notes repository. The library workflow runs while your devices are closed. Choose **Discover papers and GitHub repos** to search Crossref and GitHub in addition to your saved evidence. You can enter a more precise search phrase than the tag name. Gemini synthesizes the evidence when configured. Without a key, the report contains attributed source records and extracts. Open the project after sync to read its findings and follow the citations. **On demand** pauses scheduled runs. Archiving a project also pauses research. The workflow processes up to three due projects per run. Scheduled GitHub jobs can start later than their nominal time.

## GitHub and Gemini

The default library is **piotrlaczkowski/LibrarianAPP**, a public repository. Captures synced there are public. To use another library, change the owner, repository and branch in **Settings**. Public sources can be restored without signing in. To back up changes, save a fine-grained GitHub token with **Contents → Read and write** for the selected repository. On a Mac already signed in with GitHub CLI, **Settings → Use this Mac’s GitHub CLI login** reuses that account for sync. The device keeps pending changes across relaunches. Concurrent edits offer **Keep both versions** in the source reader.

Enable **Use Gemini on this device** and save a Gemini API key to generate briefs and cited answers. Credentials live in Keychain. Source reading, searching and topic browsing work without a key. The app reads up to 180,000 characters from a source and records a link even when the page requires sign-in or a connection.

The data repository stores Markdown in `notes/`. New captures use stable UUID filenames. Existing captures keep their original paths. The library workflow compiles source pages, topic pages, backlinks, an index and an ingestion log in `wiki/library/`. Git blob hashes tie generated briefs to their exact input revision. A push updates the wiki and a daily run enriches up to 12 sources. The Monday review links related findings to the sources behind them. Set **GEMINI_API_KEY** in the data repository’s Actions secrets for LLM enrichment. The optional **GEMINI_MODEL** variable selects the model. The default is `gemini-flash-latest`.

To install the same automation in a different data repository, copy [the two workflows](library-workflows/) to its `.github/workflows/` and [build_wiki.py](scripts/build_wiki.py) [weekly_review.py](scripts/weekly_review.py) and [run_deep_dives.py](scripts/run_deep_dives.py) to its `scripts/` directory on the default branch. The workflows write generated wiki pages, weekly reviews and requested project reports under `notes/research-digests/`.

## Install on your Mac

Requires macOS 14+, Xcode with the macOS and iOS SDKs, and XcodeGen. Run `make install-mac` and open **/Applications/NotesAppMac.app**. The installer copies an existing Documents library into Application Support and backs up the previous app and data. For an existing library installed from a ZIP, use **Settings → Import a notes.json backup** to restore missing notes from the older Documents/Notes folder.

Mac data is stored in `~/Library/Application Support/NotesApp/Notes/`. The current library and its last known good version are separate files. The app opens local data first and checks the network in the background. Background reads skip locked Keychain entries. If a rebuilt Mac app needs access to a saved credential, reconnect it in Settings. A malformed library is preserved for recovery.

## Install on iPhone

Run `xcodegen generate`, open `NotesApp.xcodeproj`, select your Apple development team for **NotesApp** and **ShareExtension**, and enable the same App Group (`group.com.piotrlaczkowski.NotesApp`) on both. Choose your connected iPhone and run the **NotesApp** scheme. For long-term installation, archive with a paid Apple Developer team and distribute through the App Store. A free Personal Team development profile expires after seven days. Synced library data is recoverable from GitHub after reinstalling. Captures awaiting backup live on the device until they sync. [Apple membership comparison](https://developer.apple.com/support/compare-memberships/)

## Build and verification

`make test` runs the persistence, sync, graph and wiki regression tests. `make build` builds both native apps. The source repository CI builds the Mac release plus the iOS simulator and device targets. Version tags attach the verified Mac ZIP to a GitHub Release. Local Mac builds are ad hoc signed. App Store and Developer ID distribution require the corresponding Apple signing credentials.
