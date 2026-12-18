# Tools

The monorepo's own tools, beside the parts': [layers.zig](layers.zig) (each part's layers, for `zig build check`), [help-topics.zig](help-topics.zig) (each Mac app's Help menu against its guide, for `zig build check`: each topic, one a line in the app's `HelpTopics.swift`, its anchor a heading's in the guide by GitHub's rules and its title that heading's text; the first topic, the guide's top, alone without one), [storefront-readme.zig](storefront-readme.zig) and [release-check.sh](release-check.sh) (the storefronts' READMEs and releases; the script tested by [release-check-test.zig](release-check-test.zig) on trees of its own, for `zig build test`), [apple-run.zig](apple-run.zig) (an app's Apple app built and run from the command line, on this Mac or in a simulator: each app's `zig build run-mac` and `zig build run-sim` build it from here and run it, as their `apple/README.md` say; `zig build check` compiles it), [mac-vm.zsh](mac-vm.zsh) (the helpers each app's `tools/screenshots.sh` sources to drive its Mac app in a terrarium VM: starting, keeping, or reusing the VM, naming it `hal` (its Local Hostname, computer name, and host name, as the mock libraries' device is, so no shot shows the VM's own, as Phonotheque's Settings › Sources did its Transcripts' host), naming the mock library's server as a NAS (`nas`) and offering a new device to pair (`offer`), each for a while giving the guest that host name, as a server answers and an offer is named by it, copying in only what changed, launching, placing, clicking a point in a window, and shooting a window (`shot --crop`) once it holds still, or at once (`shot --now`) for one that never does; every `terrarium` call's standard input closed, as some verbs read it, swallowing the rest of a script fed to zsh; as [Phonotheque's](../phonotheque/tools/README.md#screenshots) and [Cinematheque's](../cinematheque/tools/README.md#screenshots) tools/README.md say), and [vm-prompts.zig](vm-prompts.zig), below.

## Driving a Mac app in a VM

What [mac-vm.zsh](mac-vm.zsh)'s helpers do, and what an agent's own scenes need to know:

* **Key names:** terrarium's `key` takes a chord of modifiers (`ctrl`, `shift`, `alt`, `cmd`) and a key: a named one, as its help and its unknown-key error list, else the character itself, punctuation too (`cmd+,` for Settings, `cmd+[`, `cmd++`); not `cmd+comma`.
* **Holding still (`take`):** the window recorded (`record --crop`) for 1.5 seconds, still if that adds no frame past the first, but for its trailing 20 points, where a scroll bar fades for seconds after a scroll; after some 20 seconds, shot as it is, with a warning. Then a `terrarium shot --crop` of the window, which alone need settle, as a recording's frames are H.264's, lossy (some 37 dB), not a README's; `frame` makes its corners clear.
* **A moving window (`glance`):** shot at once (`shot --now --crop`), as a screen with a spinner never settles, where `shot` alone sampled it for some 5 seconds.
* **Tabs (`tab`):** a toolbar's tab clicked, then checked chosen by its accent tint (the saturation of a moment's recording of it), clicked again once, the Local Network prompt answered, if not, as a click as the app's activated is lost; the guest can't read a window's title (`kCGWindowName` needs Screen Recording, which only a layer made with terrarium's `macos/privacy-prompts` tweak grants, [below](#the-agents-macos-layer)).
* **Windows opening (`opened COUNT`):** COUNT of the app's windows, or fewer, but one, once they've held still for 3 seconds, as a launch that may open two opens one.
* **A kept VM (`KEEP_VM`):** what's there, by a sum of what made it (`vm_lacks`, `vm_mark`): a file copied in (the app, packed only when its build changed; the mock library, packed only when it changed), the VM's host name set, the desktop readied, and a step done (Settings' copy of the mock library and its NAS, made again only when the scene's commands change or the app's server starts again, as `nas` names its server as it starts).
* **Both apps in one VM:** each app's files (its app's and mock library's archives, the library, its server's data, Settings' copy, an offer's data) in a guest folder of its own, `/tmp/m/<App>` (`box`), so neither's run removes or recopies the other's; and each launch quits every app a scene launched before (listed in the guest's `/tmp/launched`), as one left running stays in front of the one `open` launches (seen on macOS 27.2), taking its keys (⌘, opened the other app's Settings) and clicks.
* **Display:** 1440×900 points at 2×, by `start --display 2880x1800` (with `--retina`), as a macOS guest ignores `resize` (terrarium's [verbs.md](https://github.com/idiomatic/terrarium/blob/main/docs/verbs.md)); `vm_up` fails if the display's otherwise (a kept VM started before), and `place` if a window wouldn't fit it.
* **Desktop:** its widgets hidden and a click on the wallpaper not revealing it (`com.apple.WindowManager`'s `StandardHideWidgets`, `StageManagerHideWidgets`, and `EnableStandardClickToShowDesktop`, taking effect at once on macOS 27.2), as a click that missed the app's window opened Calendar or Weather from a widget.

## Using VMs fast

How to keep a terrarium VM round short is terrarium's own guide, [Using VMs fast](https://github.com/idiomatic/terrarium/blob/main/docs/agents.md): one kept VM a session, builds and fixtures once, waits on conditions, few guest calls, shots and measuring, locks, and cleaning up. Beside it:

* **Standard input:** `terrarium` (and `ffmpeg`) read it, swallowing the rest of a scripted sequence: run each with `< /dev/null` (`ffmpeg -nostdin`), as [mac-vm.zsh](mac-vm.zsh)'s `tm` does.
* **This monorepo's specifics:** [In this monorepo](#in-this-monorepo), below.

### Requests for terrarium

What would make VM use faster still, in terrarium itself; each with what it would save:

* **A lossless frame from `record`** (a PNG of its last frame, or `record --png`): a stillness check and the shot in one capture; `record`'s frames are H.264 (4:2:0, about 37 dB against a shot), too lossy for published images, so scripts shoot again (1 to 2 seconds a shot).
* **A stillness wait with a mask** (`shot --still --ignore X,Y,W,H`): settling while a spinner or scroll bar moves elsewhere; one agent's shots after a scroll waited about 140 seconds each.
* **Standard input left alone** by verbs that take none, so a script's next commands aren't swallowed.
* **Windows by title, and clicks by an element's title** (Accessibility, through the guest helper): today scripts find tabs and menu items by measured coordinates and check them by color.
* **`click --scroll` on a macOS guest:** it doesn't scroll one at all, as terrarium's [agents.md](https://github.com/idiomatic/terrarium/blob/main/docs/agents.md) says, so scripts drag a scroller's knob or press keys instead.
* **Faster `click --scroll`:** about 36 ms a unit, so a long scroll takes minutes; sent as a few large pixel deltas, or a `--pixels` option, it would take a second.
* **The first `exec` after the guest idles** once took 7.7 seconds against 1.3: worth a look.
* **Photos and the media library in `macos/privacy-prompts`:** its own Unresolved (terrarium's [macos.md](https://github.com/idiomatic/terrarium/blob/main/docs/macos.md#privacy-prompts)); [vm-prompts.zig](vm-prompts.zig) raises both from the helper's child, so they name `terrarium-helper`: Photos by listing the Photos library (`~/Pictures/Photos Library.photoslibrary`, there once Photos has opened), the media library by opening the iTunesLibrary framework's library (`ITLibrary`, through the Objective-C runtime, no SDK linked). With them, making the layer would need no tool of this monorepo's.
* **Built-in apps past their welcomes:** `macos/quiet-setup` (or a tweak of its own) opening Notes, Music, Reminders, Photos, and Mail once, which otherwise ask on their first launch in every VM; terrarium's macos.md lists them as a limit.

### In this monorepo

* **Helpers:** [mac-vm.zsh](mac-vm.zsh) (above) and each app's `tools/screenshots.sh` do the above: `tm` runs terrarium off standard input; `KEEP_VM=DIR` keeps one VM (one DIR for both apps, each its own guest folder); `PREBUILT=App.app` reuses a build; `PHONOTHEQUE_MOCK=DIR` and `CINEMATHEQUE_MOCK=DIR` make the mock library once (Cinematheque's takes about 13 minutes); `APPEARANCES=dark` runs one appearance.
* **The lock:** `zig run .coordination/lock.zig -- take vm`, retried every 30 seconds; simulator-only work holds `simulator` alone.
* **The layer:** `ferry-macos` ([below](#the-agents-macos-layer)), the developer's; what would spare agents a step each round: Notes, Music, Reminders, Photos, and Mail opened once past their welcomes.

## The agents' macOS layer

Agents check the Mac apps in ephemeral terrarium VMs, and macOS stops them there with privacy prompts nobody answers: macOS has no command to grant them (`tccutil` only resets; the TCC database is SIP-protected; a PPPC profile needs MDM). So a person answers them once, in a VM saved as the layer `ferry-macos`, which agents start from instead of the bare image (`macos-27.2-quiet`).

Terrarium's `macos/privacy-prompts` tweak ([its macos.md](https://github.com/idiomatic/terrarium/blob/main/docs/macos.md#privacy-prompts)) raises, one at a time, most prompts an agent's commands meet: Desktop, Documents, and Downloads; control of System Events and Finder (Automation); Screen Recording; and Accessibility. [vm-prompts.zig](vm-prompts.zig) raises the two it doesn't, Photos and the media library. Both run through terrarium-helper (the tool by `terrarium exec`, as its child), so each prompt names terrarium-helper, as agents' commands' do, and its grant is theirs.

```
vm-prompts [--timeout SECONDS]
vm-prompts --help | --version
```

For each prompt it prints what it's asking for; if no answer comes within 3 seconds (the prompt is up), which button to click, then waits up to SECONDS (default 120) before moving on. A prompt answered after it moved on still counts. It exits 0 when every one is granted, 1 listing on stderr those that aren't (Photos among them while there's no Photos library to ask about, as a layer made so would lack its grant), and 2 on a usage error.

| Prompt | Raised by | Click |
| --- | --- | --- |
| Allow "terrarium-helper" to access your photo library? | listing `~/Pictures/Photos Library.photoslibrary` | Allow Full Access |
| Allow "terrarium-helper" to access your music, video activity, and media library in Apple Music? | opening the iTunesLibrary framework's library (`ITLibrary`) | Allow |

What neither raises, found on macOS 27.2:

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

2. Start the VM in a window, saving its work as the layer when the window closes, with the tweak (it prints the VM's ID; 4 GB of memory, no audio):

   ```sh
   terrarium run macos-27.2-quiet --memory 4096 --save ferry-macos --tweak macos/privacy-prompts
   ```

   Once the guest's helper answers, the tweak raises its prompts one at a time (the next can take 15 seconds to show), each waited for up to 90 seconds: in the VM's window, click Allow on Desktop's, Documents', and Downloads', then on System Events' and Finder's; for Screen Recording, turn on terrarium-helper in System Settings › Privacy & Security › Screen & System Audio Recording; for Accessibility, add `/usr/local/bin/terrarium-helper` with + in the pane it opens; each switch with the account's password. `terrarium ps` shows `tweaking macos/privacy-prompts` until it's done, then `running`. A prompt left ungranted fails the tweak, which stops the VM, saving nothing: start again.

3. Then, in the VM's window, open Photos once (from the Dock or `/System/Applications/Photos.app`), so it makes its library (past its welcome, if one shows), then quit it (⌘Q): with no library, the tool has nothing to raise Photos' prompt by, printing `Photos: no library yet: open Photos once in the VM to make one, then run again` and exiting 1.

4. In a second Terminal, with the VM's ID as `VM`, copy the tool in and run it:

   ```sh
   terrarium put $VM zig-out/bin/vm-prompts /Users/terra/vm-prompts
   terrarium exec $VM /Users/terra/vm-prompts
   ```

   As it prints `Raising the … prompt`, click the button it names in the VM's window, for each of the two above. It ends with `Every prompt is granted.`

5. Copy each app in and open it; in its welcome window, click Join a Library, which browses, raising "Allow "Cinematheque" to find devices on local networks?" (Phonotheque's alike): click Allow, then quit the app (⌘Q), joining nothing:

   ```sh
   terrarium put $VM var/vm/cinematheque/Build/Products/Debug/Cinematheque.app /Users/terra/Cinematheque.app
   terrarium exec $VM /usr/bin/open /Users/terra/Cinematheque.app
   terrarium put $VM var/vm/phonotheque/Build/Products/Debug/Phonotheque.app /Users/terra/Phonotheque.app
   terrarium exec $VM /usr/bin/open /Users/terra/Phonotheque.app
   ```

6. Confirm: run the tweak and the tool again; they raise nothing, printing each `granted` at once, and exit 0:

   ```sh
   terrarium tweak $VM macos/privacy-prompts; echo $?
   terrarium exec $VM /Users/terra/vm-prompts; echo $?
   ```

7. Close the VM's window (or shut the guest down) to save the layer; `terrarium layers` lists `ferry-macos` under `macos-27.2-quiet`.

A prompt left unanswered while the tool moved on stays up, those after it queued behind it; answering them in turn still grants each, as a re-run shows.

The Local Network grant follows the app, not its build: on macOS 27.2, a Phonotheque Debug build granted it, then replaced by another (`CODE_SIGNING_ALLOWED=NO`, linker-signed ad hoc, a different cdhash), at the same path and then at another, browsed without asking again; so agents' later builds, copied in anywhere, keep it (inferred to be by bundle identifier; Cinematheque's untested, as alike).

### Using it

Agents start `ferry-macos` if it's there (`terrarium layers`), else `macos-27.2-quiet`, always ephemeral and with 4 GB (`terrarium start ferry-macos --ephemeral --memory 4096`), so the layer stays as it was made. Even so, scratch data stays out of the protected folders (Desktop, Documents, Downloads; a folder of its own under the home directory, or `/tmp`), an agent clicks Allow itself on any prompt that does show (`shot`, then `click`), and keeps each wait under a minute.

A layer made before the tweak (by vm-prompts alone, when it raised the folders' prompts too) lacks Automation, Screen Recording, and Accessibility until it's made again; it still has the folders, Photos, and the media library, and agents' scripts don't yet need the rest.
