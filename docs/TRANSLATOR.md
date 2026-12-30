# AI Translator

## First use

Open **Settings → Extensions** on an Apple Silicon Mac with Metal. Run Notchly natively. Intel and translated builds retain the other Notchly features. Selecting **Install** starts a 1.35 GB download from Tencent’s Hugging Face repository. Allow at least 256 MiB of free space beyond the download. Closing Settings leaves an active transfer running. After cancellation or a failed transfer, choose Install or Retry to start again.

The first verified installation enables translation. A selection made before installation is discarded. Invoke the command again when ready. No new download is needed to change languages.

In TextEdit, select “The build failed after the update.” and choose **TextEdit → Services → Translate in Notchly**. With the default settings the translation appears in Russian. Select “Сборка завершилась с ошибкой после обновления.” and run the same command to get English. Expand **Original** to compare. **Swap Languages** reverses the direction and waits for you to start another translation.

If an app doesn’t offer the service, copy the text and choose **Translate Clipboard…** from the Notchly menu. It accepts a single copy of plain text and skips files and copies marked private or transient. macOS may ask for clipboard access. The command works with clipboard history off. Both this command and Services open a separate panel when full-screen settings hide the notch.

For manual entry choose **Translate Text…** or **Translate in Separate Panel…**. Type or paste with **⌘V** and submit with **⌘Return**. An agent approval hides the translation. Click the translation icon after the approval to resume.

## Translation languages

Open **Settings → Extensions → AI Translator → Translate into**. Choose a language to use for highlighted text, double ⌘C, Services, clipboard translation and manual input. The setting is saved across launches. Source language detection stays on.

Choose **Automatic** to switch between two languages in either direction. Expand **Language pair** to change the default English ↔ Russian pair or the fallback for other languages. If the original is already in the fallback language and outside the pair, Notchly uses the first language in the pair. Switching to a fixed language preserves these settings.

Choosing a different destination or swapping languages in the popup or panel applies only to the current session. New translations use the preference in Settings.

The available languages are Arabic, Chinese, Czech, Dutch, English, French, German, Italian, Japanese, Korean, Polish, Portuguese, Russian, Spanish, Swedish, Turkish and Ukrainian.

## Translate with double ⌘C

Turn on **Settings → Extensions → AI Translator → Translate with double ⌘C** and allow Accessibility access. Leave **Auto-translate selection** off if you want to translate only on demand. Both switches start off and share the **Excluded Apps** list.

Select text in another app. Hold Command and tap C twice within half a second, or press and release ⌘C twice. Both Copy commands go to the app. A single press or a held C key won’t start a translation. The popup appears above the selection or below it near the screen edge. Where exact placement is unavailable, Notchly uses the original drag, a compact focused field or the pointer.

The shortcut needs a fresh plain-text copy. It can work in apps that support Copy but don’t expose their selected text to Accessibility. macOS may ask for clipboard access. The original copy stays on the clipboard unless you choose **Copy** in the popup. As with ordinary Copy, clipboard history can retain the original if enabled. Protected fields, secure input, excluded apps, files and copies marked private or transient are skipped. If the app doesn’t update the clipboard, use **Services → Translate in Notchly** or **Translate Text…**.

## Translate above the selection automatically

**Auto-translate selection** is off by default and independent of language switching. After installing and enabling AI Translator, open **Settings → Extensions**. You can add private apps to **Excluded Apps** before enabling the toggle.

1. Turn on **Auto-translate selection**. Grant the running copy of Notchly access in **System Settings → Privacy & Security → Accessibility**. If the setting still shows a warning, return to Notchly and choose **Check Again**.
2. In a supported app such as TextEdit, drag across text, double-click a word or extend a selection with Shift and the arrow keys. Selection by ⌘A also works. Pause for 400 ms.
3. The bubble opens above the highlighted text, or below when space is tight. The source app retains keyboard focus. **Copy** copies the translated result locally. Click either language in the bubble to correct it and retry immediately. Use **Open Translator** to work with the original.
4. Click elsewhere, scroll outside the bubble, press Esc or switch apps to dismiss. Auto-translation pauses during manual translation and agent approvals. Disabling the extension stops monitoring. Uninstalling also resets the toggle and app exclusions.

When an app reports a stable selection without its exact position, Notchly can place the bubble near the original drag or beside a small focused input for a keyboard selection. Some [Electron apps](https://www.electronjs.org/docs/latest/tutorial/accessibility) can expose their text on request. When only the window shell is available, Notchly can briefly request this access from the foreground app and try again after about two seconds. It releases its request when the lookup finishes or is cancelled.

If no bubble appears, check the last selection status under **Settings → Extensions**. **Check Again** restarts selection monitoring. If you have multiple builds, use **Show Running App in Finder** to verify which copy needs Accessibility access. For apps that omit selection information, use Services, **Translate Clipboard…** or manual input. Notchly skips protected fields, secure input, excluded apps, selections without letters and selections exceeding the input limit. Other sensitive text can still be translated when selected. The automatic reader never sends a Copy command or reads clipboard contents.

## Expand a translation or paste it back

In the popup from automatic translation or double ⌘C, click the diagonal arrows beside **Close** for more reading space. Click again to return to the compact view.

Highlight a word or passage in an editable field, or press **⌘A** to select everything. Review the translation and click **Paste** beside **Copy**. Notchly checks that the original field still has focus and the same text is selected at the same position. Paste replaces only that selection, closes the popup and leaves the surrounding text and clipboard unchanged.

Use **Copy** for read-only pages or apps that cannot expose a single writable selection through Accessibility. If the app rejects a paste, you can still copy the translation.

## Limits and privacy

- Each session starts with automatic source detection. Auto requires four letters, or two for Chinese, Japanese and Korean. Both Chinese scripts are recognized as Chinese. For short ambiguous selections, the configured pair helps rank plausible matches. You can correct either language in the popup. Uncertain detections and identical languages offer a choice before running the model.
- The limit is 4,000 characters and 3,000 tokens including the translation prompt. Long output reaching the 1,024-token limit is marked incomplete. Split the original into smaller passages and retry.
- Check names, numbers, negations and formatting before using a result. The model can produce errors.
- Translation runs in the app. Manual input and Services require no account, external translation service or Accessibility permission. Automatic selection translation requires Accessibility access. The Settings links open the vendor’s website on request.
- **Copy** or **⌘C** on a result writes plain text to the local clipboard and skips Notchly’s clipboard history. Other local apps may retain copies. Closing the panel leaves the clipboard unchanged.
- Esc, closing the panel, five minutes of inactivity, sleep, locking or switching users clears the text. An open result remains visible when idle model memory is released after 60 seconds.

## Storage and recovery

The [pinned model](https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/tree/02969629feae5b30a9c084179517a5de188f8862) lives under `~/Library/Application Support/Notchly/Models/hy-mt3-1.8b-q4-k-m/` in a revision folder excluded from backups. **Disable** keeps it for reuse. **Uninstall** requires confirmation and removes the module’s directory and preferences. If verification fails or the app needs a different revision, use **Reinstall**. If removal fails, check folder permissions and use **Retry Uninstall**. A failed translation alone does not require downloading the model again.

The signed app includes [llama.cpp’s MIT license](../Notchly/Resources/Licenses/llama-cpp-MIT.txt) and [Tencent’s Apache license](../Notchly/Resources/Hy-MT3-LICENSE.txt). Only weights are downloaded on installation.

## Testing

Run `Tests/run.zsh` for the offline regression suite or use **Product → Test** in the Notchly scheme for the independent translator tests. Tests use synthetic files, injected failures, a controllable clock, private pasteboards and an offscreen editor. The [real-model scripts and benchmark records](../scripts/Translator/README.md) cover the separate native engine and two-process integration checks.

### Manual release checks

Use a test account with synthetic text. Repeat on the oldest supported macOS and the current release. Run the signed build from Applications, including a launch through Services with Notchly initially closed.

| ID | Action and expected result |
| --- | --- |
| T01 | Open Extensions on a fresh install. Check for no model transfer, inference or permission prompt. |
| T02 | Click Install twice, close Settings and reopen it. Verify one transfer, progress and activation after verification. |
| T03 | Cancel or interrupt the transfer or quit. Confirm no automatic restart or usable partial file. Exercise HTTP errors with the offline fixtures. |
| T04 | Run storage, header, size and digest failures. Confirm a specific error and preservation of an earlier working revision. |
| T05 | Disconnect networking and relaunch. Check English ↔ Russian, a custom pair, a third language and fixed targets. |
| T06 | Try whitespace, “OK”, identical languages and oversized passages. Check actionable errors and manual correction. |
| T07 | Submit successive requests, then press Esc during generation. Verify focus returns and no late result appears. |
| T08 | Change target, swap and copy. Verify the clipboard changes only on request. Check VoiceOver, keyboard navigation and Reduce Motion. |
| T09 | Lock, sleep or switch users during generation. Verify no text on any display and a clean session on return. |
| T10 | Trigger playback, agent approvals and full screen. Verify explicit resume, separate panel, display placement and restoration of music controls. |
| T11 | Disable, re-enable and uninstall during work. Verify reuse, cancellation, memory release and removal. |
| T12 | Exercise modified files, unreadable files and failed deletion with the fixtures. Verify repair and retry are offered. |
| T13 | Check that automatic translation starts off and requests access only on opt-in. Test highlighting in TextEdit and a browser. Try a short phrase near each screen edge and on an external display. Check focus, Copy, Open Translator and dismissal. |
| T14 | Exclude an app and try protected fields, fast reselection, interrupted gestures, switching apps, locking and disabling. Verify there is no stale translation or clipboard change. |
| T15 | Try nested web content, an Electron editor and keyboard selection. Switch apps during a delayed lookup and check for no stale popup. |
| T16 | Turn off clipboard history. Copy plain text in an app with no selection support and use Translate Clipboard in full screen. Verify the input stays on the clipboard, then check a concealed copy is rejected. |
| T17 | Enable only double ⌘C. Check ordinary Copy, held C, two taps within 0.5 seconds, an intervening key, switching apps and unchanged or protected copies. Test mouse and keyboard selections in native and web editors, including on an external display. Check the original copy and keyboard focus are preserved. |
| T18 | Expand and collapse a long result near each display edge. Check that the popup stays on screen and the source keeps focus. Repeat with Reduce Motion on. |
| T19 | In TextEdit, select the second occurrence of a repeated phrase after an emoji. Try both popup triggers. Check Paste replaces just that occurrence, closes the popup and preserves the clipboard. Repeat with ⌘A. Check a read-only page offers Copy only. |

Before distribution, verify the production signature, update path, lock screen, battery, music and agent notifications. Score every language pair with a bilingual reviewer and check memory in Instruments on the target hardware.
