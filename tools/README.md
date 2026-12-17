# Tools

The monorepo's own tools, beside the parts': [layers.zig](layers.zig) (each part's layers, for `zig build check`), [help-topics.zig](help-topics.zig) (each Mac app's Help menu against its guide, for `zig build check`: each topic, one a line in the app's `HelpTopics.swift`, its anchor a heading's in the guide by GitHub's rules and its title that heading's text; the first topic, the guide's top, alone without one), [storefront-readme.zig](storefront-readme.zig) and [release-check.sh](release-check.sh) (the storefronts' READMEs and releases; the script tested by [release-check-test.zig](release-check-test.zig) on trees of its own, for `zig build test`), [apple-run.zig](apple-run.zig) (an app's Apple app built and run from the command line, on this Mac or in a simulator: each app's `zig build run-mac` and `zig build run-sim` build it from here and run it, as their `apple/README.md` say; `zig build check` compiles it), [mac-vm.zsh](mac-vm.zsh) (the helpers each app's `tools/screenshots.sh` sources to drive its Mac app in a terrarium VM: starting, keeping, or reusing the VM, naming it `hal` (its Local Hostname, computer name, and host name, as the mock libraries' device is, so no shot shows the VM's own, as Phonotheque's Settings › Sources did its Transcripts' host), naming the mock library's server as a NAS (`nas`) and offering a new device to pair (`offer`), each for a while giving the guest that host name, as a server answers and an offer is named by it, copying in only what changed, launching, placing, clicking a point in a window, and shooting a window once it holds still, or at once for one that never does; every `terrarium` call's standard input closed, as some verbs read it, swallowing the rest of a script fed to zsh; as [Phonotheque's](../phonotheque/tools/README.md#screenshots) and [Cinematheque's](../cinematheque/tools/README.md#screenshots) tools/README.md say), and [vm-prompts.zig](vm-prompts.zig), below.

## Driving a Mac app in a VM

What [mac-vm.zsh](mac-vm.zsh)'s helpers do, and what an agent's own scenes need to know:

* **Key names:** terrarium's `key` takes a chord of modifiers (`ctrl`, `shift`, `alt`, `cmd`) and a key: a named one (`esc`, `return`, `tab`, `space`, `backspace`, `delete`, `home`, `end`, `pageup`, `pagedown`, `left`, `up`, `right`, `down`, `f1` to `f12`), else the character itself, punctuation too (`cmd+,` for Settings, `cmd+[`, `cmd++`); not `cmd+comma`, which it refuses.
* **Holding still (`take`):** the window recorded (`record --crop`) for 1.5 seconds, still if that adds no frame past the first, but for its trailing 20 points, where a scroll bar fades for seconds after a scroll; after some 20 seconds, shot as it is, with a warning. Then a `terrarium shot`, as a recording's frames are H.264's, lossy (some 37 dB), not a README's.
* **A moving window (`glance`):** shot at once, but `terrarium shot` samples a screen up to 9 times, 0.3 seconds apart, for two alike, so a spinner's costs some 5 seconds, the rest of the window settling meanwhile; a still screen's, under 2.
* **Tabs (`tab`):** a toolbar's tab clicked, then checked chosen by its accent tint (the saturation of a moment's recording of it), clicked again once, the Local Network prompt answered, if not, as a click as the app's activated is lost; the guest can't read a window's title (`kCGWindowName` needs Screen Recording, which the layer doesn't grant).
* **Windows opening (`opened COUNT`):** COUNT of the app's windows, or fewer, but one, once they've held still for 3 seconds, as a launch that may open two opens one.
* **A kept VM (`KEEP_VM`):** what's there, by a sum of what made it (`vm_lacks`, `vm_mark`): a file copied in (the app, packed only when its build changed; the mock library, packed only when it changed), the VM's host name set, and a step done (Settings' copy of the mock library and its NAS, made again only when the scene's commands change or the app's server starts again, as `nas` names its server as it starts).

## Using VMs fast

How to keep a terrarium VM round short; from agents' timelines, where these took a round from minutes to under a minute and a half. Project-agnostic; this monorepo's specifics follow ([In this monorepo](#in-this-monorepo)).

* **One VM a session:** keep it running across rounds (started once, ephemeral, its ID kept in your scratch directory), copying in only what changed (a rebuilt app, not unchanged data); never two at once on a host short of memory. A guest caches some of an app's declarations (its Bonjour services, from its `Info.plist`): restart the VM when they change.
* **Build once:** reuse a build across rounds (incremental, its derived data kept), and a probe's variants chosen by an environment variable in one build, not a rebuild each. Booting while building slows both: boot first or after.
* **Fixtures once:** make test data once a session and copy it in; check a server's port is free before starting one, as another session's may linger.
* **Narrow while iterating:** one scene, one appearance; every scene, light and dark, once at the end.
* **Wait on conditions, not sleeps:** the window appearing, the screen settling, a guest process or file or log line; each wait bounded (under a minute); a fixed sleep only where nothing observable signals readiness, with a one-line comment why.
* **Scrolling:** `click --scroll` costs about 36 ms a unit (`--scroll 0,4000` took about 145 seconds and barely moved a sidebar's content); drag the scroller's knob instead (scroll bars set to always show in the guest), or scroll a few large steps.
* **Shots:** `terrarium shot` waits for the screen to settle (about 1.9 seconds still, 5.4 with a spinner moving); avoid scrolling before a shot (a fading scroll bar keeps it from settling), crop to the window after, and remember shots don't include the pointer. `record`'s frames are lossy (H.264): fine for checking motion, not for published images.
* **Standard input:** `terrarium` (and `ffmpeg`) read it, swallowing the rest of a scripted sequence: run each with `< /dev/null` (`ffmpeg -nostdin`).
* **Few guest calls:** each `exec` is a round trip (about 0.3 seconds, more after the guest idles); put several commands in one; a compiled guest tool for more than a few.
* **Key names:** `key` takes punctuation as itself (`cmd+,`), not by name.
* **Finding things on screen:** a guest without Screen Recording can't read window titles, so scripts locate controls by measured coordinates; check a click took (the control's color, the screen changing) and retry once, rather than assume.
* **Prompts and banners:** answer a guest's privacy prompts (Local Network, Automation, Screen Recording) as they come, or better, in the base layer once; a notification banner (macOS's Tips, "See what's new") keeps the screen from settling: dismiss it in the base layer.
* **Measure by script, each round:** positions, colors, and shifts from the shots' pixels (2x), so a regression shows the round it appears, not rounds later.
* **Probing an app:** launch it with its standard error captured (`open --stderr FILE` on macOS) to see its warnings.
* **Locks:** if the host serializes VM use by a lock, wait for it in a short call of its own, then run the round in a fresh one, so a long wait never meets a command's timeout; check it was taken before going on.
* **Time it:** stamp each step (`zmodload zsh/datetime` for `$EPOCHREALTIME`) and report the round's steps and seconds, so the next costs can be cut.
* **Clean up:** stop the VM, release any lock, unregister apps you built (macOS: `lsregister -u`), shut down simulators you booted, and stop servers you started.

### Requests for terrarium

What would make VM use faster still, in terrarium itself; each with what it would save:

* **`shot --now`:** one capture, no settling; `shot` waits for two matching samples, about 5.4 seconds on a moving screen (a spinner) against 1.9 on a still one: about 4 seconds a shot.
* **`shot --crop X,Y,W,H`:** a region alone, sparing each script a crop step and a full-screen PNG.
* **A lossless frame from `record`** (a PNG of its last frame, or `record --png`): a stillness check and the shot in one capture; `record`'s frames are H.264 (4:2:0, about 37 dB against a shot), too lossy for published images, so scripts shoot again (1 to 2 seconds a shot).
* **A stillness wait with a mask** (`shot --still --ignore X,Y,W,H`): settling while a spinner or scroll bar moves elsewhere; one agent's shots after a scroll waited about 140 seconds each.
* **Standard input left alone** by verbs that take none, so a script's next commands aren't swallowed.
* **Named punctuation in `key`** (`comma`, `period`, `slash`), or a list of key names in its help: agents tried `cmd+comma`, costing a round each.
* **Windows by title, and clicks by an element's title** (Accessibility, through the guest helper): today scripts find tabs and menu items by measured coordinates and check them by color.
* **Faster `click --scroll`:** about 36 ms a unit, so a long scroll takes minutes; sent as a few large pixel deltas, or a `--pixels` option, it would take a second.
* **The first `exec` after the guest idles** once took 7.7 seconds against 1.3: worth a look.
* **A macOS tweak or helper command for its privacy prompts** (say `macos/helper-privacy`, beside `macos/quiet-setup`): raising, one at a time, each prompt `terrarium-helper`'s commands meet, for a person to answer once in a VM saved as a base layer, and saying which are granted; macOS grants none without a person (TCC, under SIP), so raising them is what a tool can do. The ones agents meet: Files and Folders (Desktop, Documents, Downloads), Photos, and the media library, which [vm-prompts.zig](vm-prompts.zig) raises today (a working example to start from: each prompt raised by touching what it guards, from the helper's child process, so it names `terrarium-helper`; its answer awaited, bounded; exit 0 when all are granted, 1 listing those not); and those it doesn't yet, which cost agents a step each round: Local Network (an app's first browse; the helper's when it launches an app with `open --stderr`), Automation (the helper controlling System Events and Finder), Accessibility (clicking by an element's title), and Screen Recording (the guest reading window titles, or capturing itself). With it, `macos/quiet-setup` could also open the built-in apps once past their welcomes (Notes, Music, Reminders, Photos, Mail), which otherwise ask on their first launch in every VM.

### In this monorepo

* **Helpers:** [mac-vm.zsh](mac-vm.zsh) (above) and each app's `tools/screenshots.sh` do the above: `tm` runs terrarium off standard input; `KEEP_VM=DIR` keeps one VM (one DIR for both apps); `PREBUILT=App.app` reuses a build; `PHONOTHEQUE_MOCK=DIR` and `CINEMATHEQUE_MOCK=DIR` make the mock library once (Cinematheque's takes about 13 minutes); `APPEARANCES=dark` runs one appearance.
* **The lock:** `zig run .coordination/lock.zig -- take vm`, retried every 30 seconds; simulator-only work holds `simulator` alone.
* **The layer:** `ferry-macos` ([below](#the-agents-macos-layer)), the developer's; what would spare agents a step each round: Local Network and Automation allowed for the helper, and Notes, Music, Reminders, Photos, and Mail opened once past their welcomes.

## The agents' macOS layer

Agents check the Mac apps in ephemeral terrarium VMs, and macOS stops them there with privacy prompts nobody answers: macOS has no command to grant them (`tccutil` only resets; the TCC database is SIP-protected; a PPPC profile needs MDM). So a person answers them once, in a VM saved as the layer `ferry-macos`, which agents start from instead of the bare image (`macos-27.2-quiet`).

[vm-prompts.zig](vm-prompts.zig) raises every prompt an agent's commands meet, one at a time. Run by `terrarium exec`, it's terrarium-helper's child, so each prompt names terrarium-helper, as agents' commands' do, and its grant is theirs.

```
vm-prompts [--timeout SECONDS]
vm-prompts --help | --version
```

For each prompt it prints what it's asking for; if no answer comes within 3 seconds (the prompt is up), which button to click, then waits up to SECONDS (default 120) before moving on. A prompt answered after it moved on still counts. It exits 0 when every one is granted, 1 listing on stderr those that aren't (Photos among them while there's no Photos library to ask about, as a layer made so would lack its grant), and 2 on a usage error.

| Prompt | Raised by | Click |
| --- | --- | --- |
| "terrarium-helper" would like to access files in your Desktop folder. | listing `~/Desktop` | Allow |
| … your Documents folder. | listing `~/Documents` | Allow |
| … your Downloads folder. | listing `~/Downloads` | Allow |
| Allow "terrarium-helper" to access your photo library? | listing `~/Pictures/Photos Library.photoslibrary` | Allow Full Access |
| Allow "terrarium-helper" to access your music, video activity, and media library in Apple Music? | opening the iTunesLibrary framework's library (`ITLibrary`) | Allow |

What it doesn't raise, found on macOS 27.2:

* **Music, Movies, and Pictures folders:** not protected; listing and writing them (Phonotheque's `~/Music/Phonotheque`) asks nothing.
* **Removable volumes:** a disk image the helper attaches raises nothing; agents use no others.
* **Network volumes:** not raised, as agents mount none (they reach the NAS by HTTP alone).
* **Local Network:** each app's own, raised on its first browse, so only launching the app raises it; terrarium-helper's children (a command-line tool's Bonjour browse or connection) are exempt and ask nothing, so a helper tool can't stand in for an app.

### Making the layer

On the Mac, from the monorepo's top, with the layer not made yet (`terrarium layers` doesn't list `ferry-macos`):

1. Build the tool and the apps' Mac Debug builds:

   ```sh
   zig build vm-prompts
   xcodebuild -project cinematheque/apple/Cinematheque.xcodeproj -scheme Cinematheque -destination 'generic/platform=macOS' -derivedDataPath var/vm/cinematheque build CODE_SIGNING_ALLOWED=NO
   xcodebuild -project phonotheque/apple/Phonotheque.xcodeproj -scheme Phonotheque -destination 'generic/platform=macOS' -derivedDataPath var/vm/phonotheque build CODE_SIGNING_ALLOWED=NO
   ```

2. Start the VM in a window, saving its work as the layer when the window closes (it prints the VM's ID; 4 GB of memory, no audio):

   ```sh
   terrarium run macos-27.2-quiet --memory 4096 --save ferry-macos
   ```

3. In the VM's window, open Photos once (from the Dock or `/System/Applications/Photos.app`), so it makes its library (past its welcome, if one shows), then quit it (⌘Q): with no library, the tool has nothing to raise Photos' prompt by, printing `Photos: no library yet: open Photos once in the VM to make one, then run again` and exiting 1.

4. In a second Terminal, once the VM's desktop shows, with its ID as `VM`, copy the tool in and run it:

   ```sh
   terrarium put $VM zig-out/bin/vm-prompts /Users/terra/vm-prompts
   terrarium exec $VM /Users/terra/vm-prompts
   ```

   As it prints `Raising the … prompt`, click the button it names in the VM's window, for each of the five above. It ends with `Every prompt is granted.`

5. Copy each app in and open it; in its welcome window, click Join a Library, which browses, raising "Allow "Cinematheque" to find devices on local networks?" (Phonotheque's alike): click Allow, then quit the app (⌘Q), joining nothing:

   ```sh
   terrarium put $VM var/vm/cinematheque/Build/Products/Debug/Cinematheque.app /Users/terra/Cinematheque.app
   terrarium exec $VM /usr/bin/open /Users/terra/Cinematheque.app
   terrarium put $VM var/vm/phonotheque/Build/Products/Debug/Phonotheque.app /Users/terra/Phonotheque.app
   terrarium exec $VM /usr/bin/open /Users/terra/Phonotheque.app
   ```

6. Confirm: run the tool again; it raises nothing, printing each `granted` at once, and exits 0:

   ```sh
   terrarium exec $VM /Users/terra/vm-prompts; echo $?
   ```

7. Close the VM's window (or shut the guest down) to save the layer; `terrarium layers` lists `ferry-macos` under `macos-27.2-quiet`.

A prompt left unanswered while the tool moved on stays up, those after it queued behind it; answering them in turn still grants each, as a re-run shows.

The Local Network grant follows the app, not its build: on macOS 27.2, a Phonotheque Debug build granted it, then replaced by another (`CODE_SIGNING_ALLOWED=NO`, linker-signed ad hoc, a different cdhash), at the same path and then at another, browsed without asking again; so agents' later builds, copied in anywhere, keep it (inferred to be by bundle identifier; Cinematheque's untested, as alike).

### Using it

Agents start `ferry-macos` if it's there (`terrarium layers`), else `macos-27.2-quiet`, always ephemeral and with 4 GB (`terrarium start ferry-macos --ephemeral --memory 4096`), so the layer stays as it was made. Even so, scratch data stays out of the protected folders (Desktop, Documents, Downloads; a folder of its own under the home directory, or `/tmp`), an agent clicks Allow itself on any prompt that does show (`shot`, then `click`), and keeps each wait under a minute.
