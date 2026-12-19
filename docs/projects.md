# Forge projects

A project is a folder. Forge opens `ts/examples` by default with `04-lever.ts` active. Use **File → Open Project…** (⇧⌘O) or the folder button in **Project** to switch folders. Forge keeps the current design running if it belongs to the new folder. Otherwise the viewport waits for you to open a design.

## Command palette

Press **⌘K** or click the magnifying glass by the Forge title. Type a few letters of an action, setting, filename or folder. Search includes collapsed project folders. Use **↑** and **↓** to select a match. **Escape** closes the palette. Searching leaves playback running.

| Input | Result |
| --- | --- |
| `>grid` | Show only matching commands. Return toggles the viewport grid. |
| `@engine` | Show only matching files. Folder paths distinguish duplicate filenames. |
| **Return** | Run the selected command, open a model, edit the active file or reveal an asset in Finder. |
| **⌘Return** | Edit the selected TypeScript source without running it. |
| **⌘E** | Open the current model's source directly. |

The palette follows the current model. Search for a parameter to jump to its control, or find simulation actions and export tools by name. Use **Refresh project files** after adding or moving files outside Forge.

## Browse and run

Expand folders using their disclosure arrows. A click or the arrow keys select a file. Double-click or press Return on a `.ts` file to run it as the design. **File → Open TypeScript model…** (⌘O) opens a file directly and uses its containing folder as the project if it is outside the current one.

**Only run TypeScript you trust.** Forge evaluates the selected model and its imports with Node.js. Browsing a folder does not execute its contents. A model should default-export a factory returning `createEngine(...)`. Use **Edit Source…** on helper files to inspect them without executing them as designs.

- The blue cube marks the running design. The title bar includes its project-relative path, so identical filenames in different folders remain distinct.
- **Project** shows files on disk. **Assembly** shows the parts of the active design. Both trees remember their expanded folders during the current app session.
- Click the **Project** heading to reclaim space for the assembly. Its refresh button picks up added, moved and deleted files without restarting the solver. **File → Reload from disk** (⌘R) also restarts the active model.
- Secondary-click a row for **Reveal in Finder**. Double-clicking an asset also reveals it. Hidden entries, package bundles, symbolic links and `node_modules` are omitted. TypeScript declaration files (`.d.ts`) are treated as assets.

## Edit and export

**File → Code** (⌘E) opens the current model beside the viewport. Drag the divider to resize the pane, or double-click it to restore its width. **⌘F** finds text. After 350 ms without typing, Forge evaluates the draft in the model worker. The same applies to imported helpers in the entry file’s directory tree. Drafts execute as trusted Node code.

Compatible edits preserve the running iterator, clock and camera. Runtime control overrides remain in effect unless their defaults changed in the file. A syntax error leaves the last valid model running. A change requiring a new physical setup shows a rebuild message. **⌘S** saves the source and **⌘R** explicitly starts a fresh session from disk. Closing a modified pane offers Save, Cancel and Discard. **Save As…** (⇧⌘S) creates a sibling file. Saving an entry under a new name opens the new model.

See [runtime and state ownership](runtime.md) for the edit rules.

**Tools** exports the active design or selected part. Saving into the project refreshes the file tree. Picking a different row alone leaves the active design and export selection unchanged.

## Launch from Terminal

From the repository root, open a folder for browsing or include a model path relative to that folder.

```sh
open -n Forge.app --args "$PWD/ts/examples"
open -n Forge.app --args "$PWD/ts/examples" 07-qev.ts
```

A single absolute model path also works. Project-relative model paths must remain inside their folder. Forge uses a new model session when you switch designs. Opening a project does not rewrite files or install dependencies.
