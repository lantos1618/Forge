import Foundation

public enum IconName: String, Codable, CaseIterable, Sendable {
    case workspace
    case project
    case machine
    case folder
    case agent
    case conversation
    case message
    case process
    case artifact
    case note
    case send
    case stop
    case play
    case pause
    case add
    case close
    case chevronDown
    case chevronRight
    case arrowDown
    case chart
    case shield
    case hand
    case check
    case microphone
    case search
    case settings
    case bell
    case information
    case warning
    case refresh
    case spinner
    case eye, eyeSlash
    case star, heart, heartFilled, confetti
    case rocket
    case pin, pinFilled, openInPane, mapPin
    case code, image, stackedPanes, copy
    case calendar, clock, globe
    case database, card, cloud, webhook, stream, warehouse
    case edit, branch, tag, stash
    case phone, person, chevronLeft
    case sun, moon, keyboard, sliders, panel, monitor

}

extension IconName {
    /// The SF Symbol the Metal renderer rasterizes; nil means it draws the glyph itself.
    package var systemSymbolName: String? {
        switch self {
        case .workspace: "square.stack.3d.up"
        case .project: "folder.badge.gearshape"
        case .machine: "laptopcomputer"
        case .folder: "folder"
        case .agent: "cpu"
        case .conversation: "bubble.left.and.bubble.right"
        case .message: "text.bubble"
        case .process: "terminal"
        case .artifact: "doc"
        case .note: "doc.text"
        case .send: "arrow.up"
        case .stop: "stop.fill"
        case .play: "play.fill"
        case .pause: "pause.fill"
        case .add: "plus"
        case .close: "xmark"
        case .chevronDown: "chevron.down"
        case .chevronRight: "chevron.right"
        case .arrowDown: "arrow.down"
        case .chart: "chart.bar"
        case .shield: "checkmark.shield"
        case .hand: "hand.raised"
        case .check: "checkmark"
        case .microphone: "mic"
        case .search: "magnifyingglass"
        case .settings: "gearshape"
        case .bell: "bell"
        case .information: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .refresh: "arrow.counterclockwise"
        case .eye: "eye"
        case .eyeSlash: "eye.slash"
        case .star: "star.fill"
        case .heart: "heart"
        case .heartFilled: "heart.fill"
        case .pin: "pin"
        case .pinFilled: "pin.fill"
        case .openInPane: "rectangle.split.2x1"
        case .mapPin: "mappin.and.ellipse"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .image: "photo"
        case .stackedPanes: "rectangle.split.1x2"
        case .copy: "doc.on.doc"
        case .calendar: "calendar"
        case .clock: "clock"
        case .globe: "globe"
        case .database: "cylinder.split.1x2"
        case .card: "creditcard"
        case .cloud: "cloud"
        case .webhook: "arrow.triangle.branch"
        case .stream: "waveform"
        case .warehouse: "building.2"
        case .edit: "pencil"
        case .branch: "arrow.triangle.branch"
        case .tag: "tag"
        case .stash: "archivebox"
        case .phone: "phone"
        case .person: "person"
        case .chevronLeft: "chevron.left"
        case .sun: "sun.max"
        case .moon: "moon"
        case .keyboard: "keyboard"
        case .sliders: "slider.horizontal.3"
        case .panel: "sidebar.right"
        case .monitor: "desktopcomputer"
        case .spinner, .confetti, .rocket: nil
        }
    }
}
