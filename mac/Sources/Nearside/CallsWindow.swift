import NearsideCore
import NearsideMac
import SwiftUI

/// Calling from the Mac: recent calls and contacts from the phone, and a keypad. The phone places
/// the call; with Wireless debugging its sound comes to this Mac.
@MainActor
final class CallsWindowController: NSObject, NSWindowDelegate {
    private let engine: SyncEngine
    private var window: NSWindow?

    init(engine: SyncEngine) {
        self.engine = engine
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        engine.phoneBook.isOpen = true
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        engine.phoneBook.isOpen = false
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 500),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Calls"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 560, height: 420)
        window.contentView = NSHostingView(rootView: CallsView(engine: engine).tint(Theme.accent))
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Calls")
        return window
    }
}

struct CallsView: View {
    let engine: SyncEngine
    @State private var list = CallsList.recents
    @State private var query = ""
    @State private var number = ""

    enum CallsList: String, CaseIterable { case recents = "Recents", contacts = "Contacts" }

    private var book: PhoneBook { engine.phoneBook }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Picker("", selection: $list) {
                        ForEach(CallsList.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    if list == .contacts {
                        TextField("Search", text: $query)
                            .textFieldStyle(.roundedBorder)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, 38)
                .padding(.bottom, 10)
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 300)
            Divider()
            Keypad(engine: engine, number: $number, call: call)
                .frame(width: 240)
        }
        .ignoresSafeArea(edges: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .alert("Can't call", isPresented: Binding(get: { book.callProblem != nil }, set: { if !$0 { book.callProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(book.callProblem ?? "")
        }
    }

    private func call(_ number: String) {
        engine.calls.place(number)
    }

    @ViewBuilder private var content: some View {
        if engine.state != .connected {
            ContentUnavailableView("\(engine.phoneName) isn't connected", systemImage: "antenna.radiowaves.left.and.right.slash",
                                   description: Text("Contacts and recent calls appear once the phone is back on the same Wi-Fi."))
        } else if book.needsNewerPhoneApp {
            ContentUnavailableView("Update Nearside on your phone", systemImage: "arrow.down.app",
                                   description: Text("The Nearside app on your \(engine.phoneName) is from before the Calls window."))
        } else if list == .recents {
            recents
        } else {
            contacts
        }
    }

    @ViewBuilder private var recents: some View {
        if let problem = book.recentsProblem {
            ContentUnavailableView("Can't load recent calls", systemImage: "phone.badge.waveform", description: Text(problem))
        } else if !book.recentsLoaded {
            ProgressView("Loading recent calls…")
        } else if book.recents.isEmpty {
            ContentUnavailableView("No recent calls", systemImage: "phone", description: Text("Calls on your phone show up here."))
        } else {
            List(book.recents) { recent in
                RecentRow(recent: recent, name: recent.name ?? book.name(for: recent.number)) { call(recent.number) }
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder private var contacts: some View {
        if let problem = book.contactsProblem {
            ContentUnavailableView("Can't load contacts", systemImage: "person.crop.circle.badge.exclamationmark", description: Text(problem))
        } else if !book.contactsLoaded {
            ProgressView("Loading contacts…")
        } else {
            let found = book.search(query)
            if found.isEmpty {
                ContentUnavailableView(query.isEmpty ? "No contacts" : "No matches", systemImage: "person.crop.circle",
                                       description: Text(query.isEmpty ? "Contacts with a phone number show up here." : "No contact has that name or number."))
            } else {
                List(found) { contact in
                    ContactRow(contact: contact, call: call)
                }
                .listStyle(.inset)
            }
        }
    }
}

private struct RecentRow: View {
    let recent: PhoneBook.RecentCall
    let name: String?
    let call: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(missed ? .red : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(name ?? recent.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(missed ? .red : .primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(Self.when(recent.date))
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            CallButton(enabled: PhoneCalls.dialable(recent.number) != nil, action: call)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if PhoneCalls.dialable(recent.number) != nil { call() } }
    }

    private var missed: Bool { recent.kind == .missed || recent.kind == .rejected }

    private var symbol: String {
        switch recent.kind {
        case .outgoing: "phone.arrow.up.right"
        case .incoming: "phone.arrow.down.left"
        case .missed, .rejected: "phone.down"
        case .blocked: "nosign"
        case .voicemail: "recordingtape"
        }
    }

    private var detail: String {
        let kind = switch recent.kind {
        case .outgoing: "Outgoing"
        case .incoming: "Incoming"
        case .missed: "Missed"
        case .rejected: "Declined"
        case .blocked: "Blocked"
        case .voicemail: "Voicemail"
        }
        var parts = [kind]
        if name != nil, !recent.number.isEmpty { parts.insert(recent.number, at: 0) }
        if recent.count > 1 { parts.append("\(recent.count) calls") } else if recent.duration > 0 { parts.append(Self.duration(recent.duration)) }
        return parts.joined(separator: ", ")
    }

    static func duration(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : seconds < 3600 ? "\(seconds / 60) min" : "\(seconds / 3600) h \(seconds % 3600 / 60) min"
    }

    static func when(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let week = calendar.date(byAdding: .day, value: -6, to: Date()), date > week { return date.formatted(.dateTime.weekday(.wide)) }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

private struct ContactRow: View {
    let contact: PhoneBook.Contact
    let call: (String) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Avatar(title: contact.name, isNumber: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(contact.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(contact.numbers.count == 1 ? line(contact.numbers[0]) : "\(contact.numbers.count) numbers")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if contact.numbers.count == 1 {
                CallButton(enabled: PhoneCalls.dialable(contact.numbers[0].number) != nil) { call(contact.numbers[0].number) }
            } else {
                Menu {
                    ForEach(contact.numbers, id: \.self) { n in
                        Button(line(n)) { call(n.number) }.disabled(PhoneCalls.dialable(n.number) == nil)
                    }
                } label: {
                    Image(systemName: "phone.fill")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Call \(contact.name)")
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if let first = contact.numbers.first(where: { PhoneCalls.dialable($0.number) != nil }) { call(first.number) }
        }
    }

    private func line(_ n: PhoneBook.Number) -> String { n.label.isEmpty ? n.number : "\(n.label), \(n.number)" }
}

private struct CallButton: View {
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "phone.fill").font(.system(size: 12))
                .frame(width: 26, height: 26)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(enabled ? "Call" : "Not a number Nearside can call")
    }
}

/// Typing or clicking a number, and the Call button. Only digits and a leading +: codes with * and
/// # change the phone's settings, so they're never sent from here.
private struct Keypad: View {
    let engine: SyncEngine
    @Binding var number: String
    let call: (String) -> Void
    @FocusState private var focused: Bool

    private let keys: [(String, String)] = [("1", ""), ("2", "ABC"), ("3", "DEF"), ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
                                            ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"), ("+", ""), ("0", ""), ("⌫", "")]

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            VStack(spacing: 3) {
                TextField("Number", text: $number)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .regular).monospacedDigit())
                    .multilineTextAlignment(.center)
                    .focused($focused)
                    .onSubmit(placeCall)
                    .onChange(of: number) { _, new in
                        let kept = String(new.filter { $0.isNumber || " +-()".contains($0) }.prefix(24))
                        if kept != new { number = kept }
                    }
                Text(match ?? " ")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(56), spacing: 14), count: 3), spacing: 12) {
                ForEach(keys, id: \.0) { key, letters in
                    KeypadKey(key: key, letters: letters) { press(key) }
                }
            }
            Button(action: placeCall) {
                Label("Call", systemImage: "phone.fill").frame(width: 160)
            }
            .buttonStyle(AccentButtonStyle())
            .controlSize(.large)
            .disabled(!canCall)
            .keyboardShortcut(.defaultAction)
            Text(soundNote)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
            if !engine.isAvailable(.callAudio) {
                Button("Get More Features…") { LockedPrompt.show("Call sound on this Mac") }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 16)
        .background(Color.primary.opacity(0.03))
        .onAppear { focused = true }
    }

    private var canCall: Bool { engine.state == .connected && PhoneCalls.dialable(number) != nil }

    private var match: String? {
        guard number.filter(\.isNumber).count >= 6 else { return nil }
        return engine.phoneBook.name(for: number)
    }

    private var soundNote: String {
        engine.isAvailable(.callAudio)
            ? "Calls you place here talk through this Mac. Move one to the phone from its card."
            : "Calls you place here talk on your phone. Call sound on this Mac needs Wireless debugging."
    }

    private func press(_ key: String) {
        if key == "⌫" {
            if !number.isEmpty { number.removeLast() }
        } else if key != "+" || number.isEmpty {
            number.append(key)
        }
    }

    private func placeCall() {
        guard canCall else { return }
        call(number)
    }
}

private struct KeypadKey: View {
    let key: String
    let letters: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                if key == "⌫" {
                    Image(systemName: "delete.left").font(.system(size: 17))
                } else {
                    Text(key).font(.system(size: 22, weight: .regular))
                    Text(letters).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.secondary).frame(height: 10)
                }
            }
            .frame(width: 56, height: 56)
            .background(Color.primary.opacity(key == "⌫" ? 0 : hovering ? 0.12 : 0.07), in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(key == "⌫" ? "Delete" : key)
    }
}
