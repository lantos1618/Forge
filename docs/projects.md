# Forge projects

A project is a folder. Forge opens `ts/examples` by default with `lever.ts` active. Use **File → Open Project…** (⇧⌘O) or the folder button in **Project** to switch folders. Forge keeps the current design running if it belongs to the new folder. Otherwise the viewport waits for you to open a design.

## Browse and run

Expand folders using their disclosure arrows. A click or the arrow keys select a file. Double-click or press Return on a `.ts` file to run it as the design. **File → Open TypeScript model…** (⌘O) opens a file directly and uses its containing folder as the project if it is outside the current one.

**Only run TypeScript you trust.** Forge evaluates the selected model and its imports with Node.js. Browsing a folder does not execute its contents. A model should default-export a factory returning `createEngine(...)`. Use **Edit Source…** on helper files to inspect them without executing them as designs.

- The blue cube marks the running design. The title bar includes its project-relative path, so identical filenames in different folders remain distinct.
- **Project** shows files on disk. **Assembly** shows the parts of the active design. Both trees remember their expanded folders during the current app session.
- Click the **Project** heading to reclaim space for the assembly. Its refresh button picks up added, moved and deleted files without restarting the solver. **File → Reload from disk** (⌘R) also restarts the active model.
- Secondary-click a row for **Reveal in Finder**. Double-clicking an asset also reveals it. Hidden entries, package bundles, symbolic links and `node_modules` are omitted. TypeScript declaration files (`.d.ts`) are treated as assets.

## Edit and export

Use **Code** (⌘E) for the current model. **Save & Reload** (⌘S) runs the saved design. **Save As…** (⇧⌘S) creates a new sibling file so relative imports keep working. Each editor keeps its own unsaved changes when switching designs. Saving a helper opened from the tree refreshes the active design in the same project.

**Tools** exports the active design or selected part. Saving into the project refreshes the file tree. Picking a different row alone leaves the active design and export selection unchanged.

## Launch from Terminal

From the repository root, open a folder for browsing or include a model path relative to that folder.

```sh
open -n Forge.app --args "$PWD/ts/examples"
open -n Forge.app --args "$PWD/ts/examples" qev.ts
```

A single absolute model path also works. Project-relative model paths must remain inside their folder. Forge uses a new model session when you switch designs. Opening a project does not rewrite files or install dependencies.
