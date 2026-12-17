# Spike 4: marking the word

A book's whole transcript as text in the Mac app, the word being spoken marked at the display's rate, the text following it; its conclusions are in [Transcripts' README](../../apple/Phonotheque/Transcripts/README.md).

## Steps

The prototype's Mac app, *Project Hail Mary*'s transcript (150,461 words, 807,567 characters) in one `NSTextView`; a display link finding the word at the player's time (a binary search) and marking it; the text gliding at a sentence's end; each ten seconds' frames, slowest frame, and frames over 8 ms (a 120 Hz frame) logged, with the time playing and the marked word's start, and each glide and jump.

## Results

* **Reading a transcript:** 0.67 s off the main thread (0.75 s gzipped).
* **Marking keeps up:** ~600 frames each ten seconds (60 Hz), the slowest 4.1 ms, none over 8 ms; the marked word starting as it's spoken.
* **TextKit 1, not 2:** the word marked by TextKit 1's temporary attributes (its color as it's drawn, the text unedited), its line by the layout manager's line fragments, its layout non-contiguous; smooth and steady. TextKit 2 failed it twice over:
  * Its rendering attributes (its temporary marking) redraw nothing, as it draws text in layers of its own: the mark moved only as following scrolled, about every ten seconds.
  * Marking by editing the text (the word's color) redraws, but lays the word's paragraph out again, and the text below shifted as TextKit 2 settled its estimated heights: a sudden jump, most where a paragraph begins (after a pause, a grunt untranscribed).
* **Gliding:** by the display link, each frame, on Core Animation's ease-in-ease-out curve; AppKit's animator moves a clip view at once, not over time.
* **Seams:** text made in segments as it plays joins across them as one text would (a space, a paragraph's break at a pause or chapter, `⋯` where one's still to come).

## Follow-up, 2026-12-09: the Mac's moved to TextKit 2

TextKit 1 reflowed slowly as the player window was resized, laying out from the top to the line in view (as much as 198 ms a step 7.5 hours into a book), and lost the line being spoken as it did: once the margins reached their least, it reflowed with nothing held. TextKit 2 lays out only what's in view; the Mac's transcript moved to it ([Transcripts' README](../../apple/Phonotheque/Transcripts/README.md)'s The Mac's transcript as it reflows).

### Steps

In a VM (macOS 27.2, 4 GB), the mock library's *The Ninth Meridian* (8 hours, 317,856 characters of transcript) in the player at 720×720, dragged by its corner between 420 and 720 points wide 4 times over 10 seconds, at 1:51 into it and at 7.5 hours; each step of the reflow timed (temporary instrumentation), the process's CPU time read, and the marked word found in screenshots (before, 3 during a slow drag, after); then 60 seconds playing and 10 paused, the process's CPU time read. Grabbed 1 point inside the corner: 8 points in, a grab can land on the transcript's scroller (the window's height) and page the text instead.

### Results

| | TextKit 1 (before) | TextKit 1, the line held | TextKit 2, first | TextKit 2, as merged |
|---|---|---|---|---|
| Resizing: CPU, 1:51 / 7.5 h | 30% / 37% | 60% / 64% | 63% / 61% | 61% / 59% |
| Steps over a frame, 1:51 | 2 of 672 (≤ 23 ms) | 50 of 531 (≤ 34 ms) | 3 of 489 (≤ 25 ms) | 3 of 526 (≤ 22 ms) |
| Steps over a frame, 7.5 h | 5 of 658 (≤ 23 ms) | 119 of 454 (≤ 72 ms) | 17 of 442 (≤ 34 ms) | 4 of 510 (≤ 29 ms) |
| The word's line | lost, scrolled out of view | moved 105–377 points while dragging, 11 points off after | held, within a point | held, within a point |
| Playing, 60 s, four runs | 5.5–10.0%, 8.0 on average | | 12.6–14.5%, 13.9 | 8.1–10.7%, 9.4 |
| Paused | 0.1–0.4% | | 0.1–0.3% | 0.1–0.2% |

(Each a run in one VM, but for playing, two runs in each of two VMs; an earlier round, the host busier, gave TextKit 1 45% and 43% resizing, 15 and 9 steps over a frame, and the merged TextKit 2 64% and 62%, 0 and 9. TextKit 1 held its line in a prototype, not merged: the first line in view held while dragging, the word's put back as the resize ended; its numbers are from another session, where TextKit 1 itself measured 37% and 35%.)

* **Rendering attributes still redraw nothing** on macOS 27 (`addRenderingAttribute`, `invalidateRenderingAttributes(for:)`, `layoutViewport()`, nor `invalidateLayout(for:)`); telling AppKit's own views under the word to redraw does (the first TextKit 2), but that's looking into AppKit's views, and it redrew the word's whole paragraph each time the word moved: `sample` found playing's time in `_NSTextViewportElementView drawRect:` and Core Animation's commits, the follower's own code under 30 of 500 busy samples. So the word's drawn by a view of its own over the dimmed text, at its text segment's baseline: the glyphs land on their dimmed selves (no doubled edge at 4×), and nothing else draws as it moves on. What's left over TextKit 1's is gliding, TextKit 2 laying out and drawing the lines coming into view.
* **The column's edges dragged** (not a live resize): AppKit's text view shrank to what's in view and stayed so, the text unseen past its foot; it's sized to what's laid out after, growing on its own from there.
* **Where a line is:** after a reflow TextKit 2 estimates every height, so the offset in view no longer holds the same text; a line's placed by `ensureLayout(for:)` its location (laying out the text above it: nearly all of a step's 8–11 ms, measured by `sample`), scrolled to, and placed again as `layoutViewport()` lays out what's around it, until it holds. `relocateViewport(to:)` most often answered 0; laying out a rect missed the line in 61–73 of 102 steps.
* **AppKit's text view in TextKit 2** shrinks to what's in view while a live resize lasts and, as it ends, grows and scrolls to where it reckons its first line was (by `scrollToLocation`, off by the estimates' error, 3,000 points and more): the line's placed again after. Keeping its height while resizing (overriding `setFrameSize`) was dropped, as it fought AppKit's own sizing.
* **Widening as the window's live-resized** (2026-12-10, seen on a Mac after merging): the text reflowed wider but was drawn cut off at the width the resize began with, mid-glyph, blank beyond; whole again as the resize ended. Held mid-drag in a VM: AppKit's text view had followed the window (701 points), but the views it draws its text in (its content view, its rendering surfaces' group, its selection view, each clipping to its bounds) stayed 442 wide, its frame sized for them only as the resize ends; narrowing hid it. Overriding `inLiveResize` or `preservesContentDuringLiveResize` changed nothing; skipping `viewWillStartLiveResize` did, but AppKit asks that it be called. So the text view's as wide as the widest screen, never narrower (a scroll view's document view in TextKit 2 is kept its clip view's width otherwise, its `minSize` reset to it), the column centered in the clip view's width, which never scrolls sideways. Two more, found with it: with the column's width unchanged as the window's resized (the margins alone moving), nothing laid out what's in view again, so the text stayed at its old place while the spoken word moved (and AppKit's text container origin waited for the resize's end too); and a text view shrunk to what's in view as a resize began, or during it, left those views short of the text, undrawn. Resizing at 1:51 and 7.5 hours (the same drags, one VM): a step's median 8.4 and 12.2 ms, its 90th percentile 10.0 and 14.9, 3 and 13 steps over a frame, as merged 8.9 and 12.2, 10.4 and 13.8, 3 and 4 to 12; the line held within a point.
