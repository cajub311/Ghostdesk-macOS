import SwiftUI

/// A single, optional utility window. The tools run only on a button press.
struct ToolsView: View {
    @ObservedObject var tools: DeskTools
    private let mint = Color(red: 0.45, green: 0.89, blue: 0.78)
    private var text: Binding<String> {
        let key = tools.tool
        return Binding(get: { tools.prompts[key] ?? "" }, set: { tools.prompts[key] = $0 })
    }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("TOOLS").font(.caption.weight(.bold)).tracking(1.3).foregroundStyle(.secondary).padding(.horizontal, 10)
                ForEach(DeskTools.Tool.allCases) { t in
                    Button {
                        tools.tool = t
                        tools.notice = ""
                        if t == .proof { tools.inspect() }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: t.icon).frame(width: 17).foregroundStyle(t == tools.tool ? mint : .secondary)
                            Text(t.rawValue).fontWeight(t == tools.tool ? .semibold : .regular)
                            Spacer()
                            if (t == .bug && tools.recording) || (t == .quiet && !tools.sleeping.isEmpty) {
                                Circle().fill(t == .bug ? Color.red : mint).frame(width: 7, height: 7)
                            }
                        }.padding(9).background(t == tools.tool ? mint.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 8)
                if tools.origin > 0 {
                    Text("Chat #\(tools.origin)").bold()
                    Text((tools.folder as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary).help(tools.folder)
                }
            }.padding(14).frame(width: 195).background(Color.black.opacity(0.2))
            Divider()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(tools.tool.rawValue).font(.title2.bold())
                        switch tools.tool {
                        case .battle, .council: team
                        case .explain, .fork: side
                        case .queue: drafts
                        case .bug: bug
                        case .proof: proof
                        case .quiet: quiet
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                }
                if tools.busy || !tools.notice.isEmpty {
                    Divider()
                    HStack {
                        if tools.busy { ProgressView().controlSize(.small) }
                        Text(tools.notice).textSelection(.enabled).lineLimit(4)
                        Spacer()
                    }.padding(12)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.frame(minWidth: 660, minHeight: 385)
            .background(Color(nsColor: .windowBackgroundColor)).disabled(tools.busy)
    }

    private func editor(_ label: String, _ value: Binding<String>, height: CGFloat = 80) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.headline)
            TextEditor(text: value).font(.body).scrollContentBackground(.hidden)
                .accessibilityLabel(label).padding(8).frame(height: height)
                .background(.black.opacity(0.19), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.14)))
        }
    }
    private func agent(_ title: String) -> some View {
        Picker(title, selection: $tools.solo) {
            ForEach(AppDelegate.ais, id: \.1) { name, cmd in Text(name).tag(cmd) }
        }.frame(maxWidth: 280)
    }
    private func hint(_ s: String) -> some View {
        Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.borderedProminent).controlSize(.large)
    }

    @ViewBuilder private var team: some View {
        let battle = tools.tool == .battle
        hint(battle
             ? "Give each AI a separate Git copy starting at the latest commit. Uncommitted edits stay here. Choose a favorite without merging anything."
             : "Ask independently, compare objections, then pick one AI to give a verdict. Each round opens fresh chats and asks for advice only.")
        if let r = tools.current {
            results(r)
            Divider()
        }
        editor(battle ? "What should they build?" : "What should they decide?", text)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(AppDelegate.ais, id: \.1) { name, cmd in
                Toggle(name.replacingOccurrences(of: " Chat", with: ""), isOn: Binding(get: { tools.team.contains(cmd) }, set: { on in
                    if on { tools.team.append(cmd) } else { tools.team.removeAll { $0 == cmd } }
                })).disabled(tools.team.count >= 3 && !tools.team.contains(cmd))
            }
        }
        primary(battle ? "Start battle" : "Ask the council") { tools.launch() }
            .disabled(tools.team.count < 2 || tools.input.isEmpty)
        hint(tools.current == nil ? "Choose two or three AIs." : "Starting again replaces this comparison. Existing chats stay open.")
    }

    @ViewBuilder private func results(_ r: DeskTools.Round) -> some View {
        HStack {
            Text(r.tool == .battle ? "Compare versions" : ["Independent answers", "Debate", "Verdict"][r.step]).font(.headline)
            Spacer()
            Button("Refresh replies") { tools.refresh() }
        }
        Text(r.question).lineLimit(3).textSelection(.enabled)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(r.answers) { a in
                    VStack(alignment: .leading, spacing: 8) {
                        Button("\(a.ai)   #\(a.id)") { Desk.shared.find(a.id)?.focus() }
                        Text(a.status).font(.caption).foregroundStyle(mint)
                        if r.tool == .battle {
                            Text((a.folder as NSString).lastPathComponent).font(.caption).lineLimit(2)
                                .textSelection(.enabled).help(a.folder)
                        }
                        ScrollView {
                            Text(a.text.isEmpty ? "Open the chat to see progress." : a.text)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 122)
                        if r.tool == .battle {
                            if !a.evidence.isEmpty {
                                DisclosureGroup("Test evidence") {
                                    Text(a.evidence).font(.caption).textSelection(.enabled)
                                }
                            }
                            Button(r.winner == a.id ? "✓ Favorite" : "Pick this one") { tools.pick(a.id) }
                        }
                    }.padding(12).frame(width: r.answers.count == 1 ? 380 : 204, alignment: .leading)
                        .background(r.winner == a.id ? mint.opacity(0.13) : .black.opacity(0.17), in: RoundedRectangle(cornerRadius: 10))
                }
            }.padding(.bottom, 4)
        }
        if r.tool == .council && r.step < 2 {
            if r.step == 1 { agent("Decide with") }
            hint(r.step == 0 ? "Share the completed replies with the same AIs for critique." : "Share the debate with your chosen AI for one recommendation.")
            primary(r.step == 0 ? "Start debate" : "Get verdict") { tools.launch(true) }.disabled(!r.complete)
        }
    }

    @ViewBuilder private var side: some View {
        let fork = tools.tool == .fork
        hint(fork ? "Start a new chat with the quoted answer in a new Git copy of the latest commit. Your original stays open. Earlier file versions and unsaved edits are not copied."
                  : "Ask a separate chat for a simple explanation and an example. Only the excerpt and question go with it.")
        Button("Get last completed reply") { tools.loadAnswer() }
        editor("Selected text or earlier answer", $tools.selected, height: 112)
        editor(fork ? "What should change?" : "Question (optional)", text, height: 54)
        agent("Ask")
        primary(fork ? "Try in a new copy" : "Open a side chat") { tools.launch() }
            .disabled(tools.selected.isEmpty || (fork && tools.input.isEmpty))
    }

    @ViewBuilder private var drafts: some View {
        hint("Keep up to five tasks for this chat until you quit. They wait here until you send one after the AI finishes. Check that its input box is clear.")
        ForEach(tools.queue) { d in
            HStack {
                Text(d.text).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                Button { tools.shift(d.id, by: -1) } label: { Image(systemName: "arrow.up") }
                    .disabled(d.id == tools.queue.first?.id).help("Move up")
                Button { tools.shift(d.id, by: 1) } label: { Image(systemName: "arrow.down") }
                    .disabled(d.id == tools.queue.last?.id).help("Move down")
                Button("Edit") { tools.prompts[.queue] = d.text; tools.editing = d.id }
                Button("Remove") { tools.discard(d.id) }
            }.padding(8).background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        }
        editor(tools.editing == nil ? "Next task" : "Edit task", text)
        HStack {
            Button(tools.editing == nil ? "Add to list" : "Save changes") { tools.saveDraft() }.disabled(tools.input.isEmpty)
            if tools.editing != nil {
                Button("Cancel") { tools.editing = nil; tools.prompts[.queue] = "" }
            }
            Spacer()
            primary("Send first to #\(tools.origin)") { tools.sendFirst() }.disabled(tools.queue.isEmpty || tools.editing != nil)
        }
    }

    @ViewBuilder private var bug: some View {
        hint("In a disposable local preview, record up to 40 clicks on buttons, tabs or disclosure controls on one page. Typed values, forms and links are skipped.")
        if let page = tools.browser, page.win != nil {
            Text("Browser #\(page.id)  ·  \(page.title)").lineLimit(1)
        } else {
            Label("Open a local test page in Show → Browser, then reopen Tools from that page.", systemImage: "safari")
                .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            if tools.recording {
                Circle().fill(.red).frame(width: 8, height: 8)
                primary("Stop recording") { tools.record(false) }
                hint("Click the controls in your preview.")
            } else {
                Button(tools.clicks.isEmpty ? "Start recording" : "Record again") { tools.record(true) }
                    .disabled(tools.browser?.win == nil)
                if !tools.clicks.isEmpty { Button("Clear") { tools.clearRecording() } }
            }
        }
        if !tools.clicks.isEmpty {
            ForEach(tools.clicks.indices, id: \.self) { i in
                Text("\(i + 1).  \(tools.clicks[i]["label"] ?? "")").lineLimit(2)
            }
            TextField("Text expected at the end (optional)", text: $tools.expected)
            editor("What went wrong?", text, height: 50)
            hint("Reset your preview to its starting state. Replay clicks the actual buttons again.")
            HStack {
                primary("Replay clicks") { tools.replay() }
                Button("Copy report") { if !Desk.hidden { Engine.copy(tools.bugNote) } }
            }
            if !tools.report.isEmpty { Text(tools.report).bold() }
            if let folder = tools.recordedFolder {
                agent("Ask")
                hint("Fix in " + (folder as NSString).abbreviatingWithTildeInPath)
                Button("Open a fix chat with this report") { tools.launch() }
            } else {
                hint("Copy this report to a chat in the project folder.")
            }
        }
    }
    @ViewBuilder private var proof: some View {
        hint("Look for test commands in the latest Claude or Codex request. Unmatched logs and unsupported tools stay unverified.")
        Button("Refresh evidence") { tools.inspect() }
        Text(tools.evidence).font(.system(.body, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 10))
    }
    @ViewBuilder private var quiet: some View {
        hint("Minimize windows where every chat is busy. They return on a question, a failure or a finished task. Mixed windows and tabs stay in place.")
        primary("Hide busy windows") { tools.quiet() }
        if !tools.sleeping.isEmpty {
            Button("Bring back all (\(tools.sleeping.count))") { tools.wake(all: true) }
        }
    }
}
