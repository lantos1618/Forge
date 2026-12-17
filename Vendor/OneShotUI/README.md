# OneShotUI for Swift

OneShotUI is a dependency-free Swift package for building custom UIs on macOS and iOS. It provides interactive charts, workflow views, and developer tools with component state and drawing commands your app presents.

[Kanban](#kanban) · [Panes and windows](#panes-and-windows) · [Agent Ops](#agent-ops) · [Trace replay](#trace-replay) · [Earth](#earth) · [Binary inspector](#binary-inspector) · [Components](#supported-components) · [Install](#install)

## Demos

[Download demo media](https://github.com/lantos1618/oneshot-ui-swift/releases/tag/demo-media)

### Kanban

Move a card into Review and watch the board reflow.

![A Kanban card lifts from Backlog and settles into Review.](https://github.com/lantos1618/oneshot-ui-swift/releases/download/demo-media/kanban.gif)

### Panes and windows

#### Split panes

Drag the dividers to resize nested panes and snap to a half-width or half-height split. Double-click a divider to reset it. [Split pane source](Sources/OneShotUI/UISplitPane.swift)

![Explorer, editor, and terminal panes resize on two axes, snap to half, and reset.](https://github.com/lantos1618/oneshot-ui-swift/releases/download/demo-media/split-panes.gif)

#### Window integration

Your app owns window creation, docking, and moving tabs between windows. `OneShotUIAppKit` can observe when an `NSWindow` closes. [Window-close observer source](Sources/OneShotUIAppKit/WindowCloseObservation.swift)

Sting host example rendered offscreen.

![A pane docks below the editor, then a tab tears out into a separate window.](https://github.com/lantos1618/oneshot-ui-swift/releases/download/demo-media/sting-docking-transparent.gif)

### Agent Ops

Trace simulated jobs across agent teams and see what happens when a human approval clears.

![Agent transit map with moving jobs, queue counts, and an approval event.](https://github.com/lantos1618/oneshot-ui-swift/releases/download/demo-media/agent-ops.gif)

### Trace replay

Replay nested agent and tool calls, then inspect a failed span and its retry. [Trace waterfall source](Sources/OneShotUI/UITraceWaterfall.swift)

![A trace waterfall replays a run with a failed metrics request and a successful retry.](https://github.com/lantos1618/oneshot-ui-swift/releases/download/demo-media/trace-replay.gif)

### Earth

Spin the globe and highlight a route to see its path and latency.

![Rotating dot globe with animated routes between cities and a latency list.](https://github.com/lantos1618/oneshot-ui-swift/releases/download/demo-media/earth.gif)

### Binary inspector

Click a region of the byte map to jump to its hex offset and inspect decoded values. [Byte map source](Sources/OneShotUI/UIByteMap.swift) · [Hex editor source](Sources/OneShotUI/UIBinaryHexEditor.swift)

![A click on the entropy map updates the selected bytes and the decoded values in the inspector.](https://github.com/lantos1618/oneshot-ui-swift/releases/download/demo-media/binary-inspector.gif)

## Supported components

| Area | Components | Swift source |
| --- | --- | --- |
| Layout and navigation | Split panes, tabs, sidebars, virtual trees, menus, and toolbars | [Split pane](Sources/OneShotUI/UISplitPane.swift) · [Tabs](Sources/OneShotUI/UITabs.swift) |
| Boards and scheduling | Kanban, Gantt, calendar scheduler, timelines, and swimlanes | [Kanban](Sources/OneShotUI/UIKanban.swift) · [Scheduler](Sources/OneShotUI/UICalendarScheduler.swift) |
| Forms and feedback | Date, time, and time-zone fields, autocomplete, sliders, signatures, alerts, and notifications | [Date picker](Sources/OneShotUI/UIDatePicker.swift) · [Form](Sources/OneShotUI/UIForm.swift) |
| Data and visualization | Data grids, Cartesian and candlestick charts, Sankey diagrams, treemaps, world maps, and globes | [Data grid](Sources/OneShotUI/UIDataGridView.swift) · [Charts](Sources/OneShotUI/UICartesianChart.swift) |
| AI and workflows | Chat, agent composer, agent-run views, trace waterfall, permission requests, and workflow models | [Agent run](Sources/OneShotUI/UIAgentRunView.swift) · [Composer](Sources/OneShotUI/UIAgentComposer.swift) |
| Editing and inspection | Rich text, code tabs, diffs, byte and entropy maps, hex editing, and a terminal view | [Rich text editor](Sources/OneShotUI/UIRichTextEditor.swift) · [Binary view](Sources/OneShotUI/UIBinaryView.swift) |
| Media and collaboration | Image comparison, lightbox, carousel, audio controls, anchored comments, and live presence | [Image compare](Sources/OneShotUI/UIImageCompare.swift) · [Comments](Sources/OneShotUI/UIAnchoredComments.swift) |
| Forms and controls | Single and multi-line fields, passwords, verification codes, file input, phone and currency fields, tags, sliders, steppers, calendar and color picker | [Form components](Sources/OneShotUI/UIFormComponents.swift) · [Calendar](Sources/OneShotUI/UICalendar.swift) · [Sliders](Sources/OneShotUI/UISlider.swift) |
| Lists and layout | Accordion, sortable tables, virtual tree rows, advanced tabs, dialogs and editor chrome | [Tables](Sources/OneShotUI/UIListComponents.swift) · [Tree geometry](Sources/OneShotUI/UIVirtualTreeLayout.swift) · [Tabs](Sources/OneShotUI/UITabs+Advanced.swift) |
| macOS adapters | Native single-line, multi-line, password, code, tag and file inputs, context menus, hover intent, and window-close observation | [AppKit adapters](Sources/OneShotUIAppKit) |

## Install

Requires Swift 6.2, macOS 14+ or iOS 17+.

Add the package and select the products your target uses in `Package.swift`:

```swift
// In the package's dependencies array
.package(url: "https://github.com/lantos1618/oneshot-ui-swift.git", branch: "main")

// In your target's dependencies array
.product(name: "OneShotUI", package: "oneshot-ui-swift")
```

| Product | Use it for |
| --- | --- |
| `OneShotUI` | Shared component state, layout, drawing, and motion |
| `OneShotUIMetal` | Rendering drawing commands with Metal on macOS |
| `OneShotUIAppKit` | Native text editing, context menus, and window-close observation on macOS |
| `OneShotUIUIKit` | Hosting a draggable floating sheet on iOS |

On iOS, use the shared core with your own renderer.

## Add a macOS context menu

Add the `OneShotUIAppKit` product alongside `OneShotUI` in the macOS target. Keep one menu owner per view, pass a point in that view’s coordinate system, and route the selected ID to the app’s commands. Use a weak capture if the handler refers back to the view owner.

```swift
import AppKit
import OneShotUI
import OneShotUIAppKit

@MainActor final class DocumentActions {
    private let menu = NativeContextMenu(
        items: [UIMenuItem("open", "Open"), UIMenuItem("rename", "Rename…")],
        label: "Document actions", resolveInk: { $0 })

    func show(at point: NSPoint, in view: NSView, handle: @escaping (String) -> Void) throws {
        menu.onSelect = { handle($0.id) }
        try menu.show(at: point, in: view)
    }
}
```

To exercise the first frame on a Metal-capable Mac without opening any windows, run `ONESHOT_TEST_OFFSCREEN_METAL=1 swift test --filter ContextMenuCanvasTests`.

## Draw a chart

```swift
import OneShotUI

var drawing = DrawingList<ControlAction>(width: 320, height: 242)
UICandlestickChart.draw(
    UICandlestickChart.example,
    id: "prices",
    in: Rect(0, 0, 320, 242),
    selectedIndex: 0,
    into: &drawing
)
```

The result contains `drawing.commands` for the renderer and `drawing.hits` for the host to route input. To change the highlighted candle, update `selectedIndex` and draw again.

## Floating sheets on iOS

`UIFloatingSheetView` hosts a cached editor or Metal surface at minimized, half-height, and expanded stops. Add the `OneShotUIUIKit` product to your iOS target.

```swift
import OneShotUI
import OneShotUIUIKit

let sheet = UIFloatingSheetView()
parentView.addSubview(sheet)
sheet.contentView.addSubview(editorSurface)
sheet.configure(
    layout: UIFloatingSheetLayout(safe: usableBounds),
    width: usableBounds.width - 16,
    detent: .minimized
)
sheet.setDetent(.expanded)
```

Lay out content in its expanded bounds. The host moves and clips it while dragging. Controls in `accessoryView` follow the sheet and fade as it approaches the middle stop. Use `onSettled` to synchronize the selected detent. Reduce Motion makes the transition immediate.

Touch menus can request 44-point rows and pass a `scrollOffset` to `UIMenuPanelLayout`. Omitting the offset keeps the selected row visible.

## Package and host boundary

Your app chooses a renderer and supplies its theme, animation clock, native input, and accessibility integration. Use `ControlRegion.acceptsInput` for pointer and keyboard routing, and retain the full hit list for accessibility.

The interactive catalog and offscreen renderer live in the Sting checkout under `impl/swift/Examples`. To run the package's headless tests from the package root:

```sh
swift test --jobs 2 --no-parallel
```

See [NOTICE.md](NOTICE.md) for source attribution. This package includes no license file.
