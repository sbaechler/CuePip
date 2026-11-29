import SwiftData
import SwiftUI

extension StudyTrack {
    var shortTitle: String {
        switch self { case .all: UI("全部"); case .english: UI("英语"); case .japanese: UI("日语"); case .everyday: UI("日常") }
    }
}

struct CollectionStrip: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var marker
    @State private var draft: StudyLens?
    private var activeID: String { state.selectedViewID?.uuidString ?? state.track.rawValue }

    var body: some View {
        HStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 3) {
                        ForEach(StudyTrack.allCases, id: \.self) { t in
                            tab(t.shortTitle, id: t.rawValue) { state.select(t) }
                        }
                        ForEach(state.views) { v in
                            tab(v.name, id: v.id.uuidString) { state.select(v.track, view: v) }
                                .contextMenu { Button(UI("编辑视图")) { draft = v } }
                        }
                    }.padding(3)
                }
                .scrollIndicators(.hidden)
                .onChange(of: activeID, initial: true) { _, id in proxy.scrollTo(id) }
            }
            if state.track.supportsKinds && state.currentView == nil {
                Picker(UI("内容类型"), selection: Bindable(state).kind) {
                    ForEach(StudyKind.allCases, id: \.self) { k in
                        Text(k == .all ? UI("全部类型") : L10n.key(k.title)).tag(k)
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if let current = state.currentView {
                Button { draft = current } label: { Image(systemName: "slider.horizontal.3") }
                    .help(UI("编辑视图")).accessibilityLabel(UI("编辑视图"))
            }
            Button { draft = StudyLens(track: state.track, kind: state.kind, tag: state.selectedTagPaths.count == 1 ? state.selectedTagPaths[0] : "") } label: {
                Label(UI("新建视图"), systemImage: "bookmark").labelStyle(.titleAndIcon)
                    .font(.caption.weight(.medium)).foregroundStyle(Folio.accent).fixedSize()
            }.help(UI("新建视图")).accessibilityLabel(UI("新建视图"))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 22).padding(.vertical, 6)
        .background(VaultPaper.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(VaultPaper.rule).frame(height: 1) }
        .sheet(item: $draft) { value in CollectionEditor(initial: value) }
    }

    private func tab(_ name: String, id: String, select: @escaping () -> Void) -> some View {
        let chosen = activeID == id
        return Button(action: select) {
            Text(name).lineLimit(1).font(.system(size: 13, weight: chosen ? .semibold : .regular))
                .padding(.horizontal, 12).frame(height: 30)
                .foregroundStyle(chosen ? Folio.accent : VaultPaper.ink)
                .background {
                    if chosen { RoundedRectangle(cornerRadius: 8).fill(Folio.wash).matchedGeometryEffect(id: "collection", in: marker) }
                }.contentShape(.rect)
        }.id(id).accessibilityAddTraits(chosen ? .isSelected : [])
            .animation(reduced ? nil : Folio.motion, value: activeID)
    }
}

private struct CollectionEditor: View {
    @Environment(AppState.self) private var state
    @Environment(\.dismiss) private var dismiss
    @Query private var cards: [MemoryItem]
    @State private var draft: StudyLens
    init(initial: StudyLens) { _draft = State(initialValue: initial) }
    private var existing: Bool { state.views.contains { $0.id == draft.id } }
    private var trimmed: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var result: StudyLens { StudyLens(id: draft.id, name: trimmed, track: draft.track, kind: draft.kind, tag: draft.tag) }
    private var invalidTag: Bool { result.tag.lowercased().hasPrefix("study/") }
    private var duplicate: Bool {
        state.views.contains { $0.id != draft.id && $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame } ||
        StudyTrack.allCases.contains { $0.shortTitle.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(existing ? UI("编辑视图") : UI("新建视图")).font(.title2.weight(.semibold))
            Text(UI("视图按条件显示卡片，不会复制卡片。")).foregroundStyle(.secondary)
            LabeledContent(UI("名称")) { TextField(UI("例如：N2 文法"), text: $draft.name) }
            Picker(UI("分类"), selection: $draft.track) {
                ForEach(StudyTrack.allCases, id: \.self) { t in Text(t.shortTitle).tag(t) }
            }.pickerStyle(.segmented)
            if draft.track.supportsKinds {
                Picker(UI("内容类型"), selection: $draft.kind) {
                    ForEach(StudyKind.allCases, id: \.self) { k in Text(L10n.key(k.title)).tag(k) }
                }.pickerStyle(.segmented)
            }
            LabeledContent(UI("标签（可选）")) { TextField(UI("例如：JLPT/N2"), text: $draft.tag) }
            let tags = Array(Set(cards.flatMap(\.normalizedTags).filter { !$0.lowercased().hasPrefix("study/") })).sorted()
            let matches = tags.filter { draft.tag.isEmpty || $0.localizedCaseInsensitiveContains(draft.tag) }
            if !matches.isEmpty {
                ScrollView(.horizontal) { HStack { ForEach(matches.prefix(8), id: \.self) { t in Button(t) { draft.tag = t }.controlSize(.small) } } }
            }
            if draft.track == .all && TagPath.normalize(draft.tag).isEmpty {
                Text(UI("只填名称即可创建分类；新卡会自动带上同名标签。")).font(.caption).foregroundStyle(.secondary)
            }
            if invalidTag { Text(UI("请选择普通标签，Study/ 路径用于内置分类。")).font(.caption) }
            if duplicate { Text(UI("这个名称已在使用。")).foregroundStyle(.secondary) }
            Divider()
            HStack {
                if existing {
                    Button(UI("移除视图"), role: .destructive) { state.removeView(draft.id); dismiss() }.help(UI("只移除视图，保留所有卡片"))
                }
                Spacer()
                Button(UI("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(UI("保存")) {
                    state.saveView(result); dismiss()
                }.buttonStyle(VaultGlassButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || duplicate || invalidTag || (draft.track == .all && result.tag.isEmpty))
            }
        }.padding(22).frame(width: 455).background(VaultPageBackground()).tint(Folio.accent)
    }
}

enum AddDestination: CaseIterable { case note, card, material }
struct AddContentPalette: View {
    let select: (AddDestination) -> Void
    @State private var hovered: AddDestination?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(UI("添加内容")).font(.headline).padding(.horizontal, 9).padding(.vertical, 7)
            row(.note, "tray.and.arrow.down", UI("随手记"), UI("先存入收件箱"), "⇧⌘N")
            row(.card, "rectangle.and.pencil.and.ellipsis", UI("手写卡片"), UI("直接填写正面和背面"), "⌘N")
            row(.material, "rectangle.stack.badge.plus", UI("从材料制卡"), UI("粘贴文章或导入文件、词库"), "⇧⌘I")
        }.padding(7).frame(width: 300)
    }
    private func row(_ d: AddDestination, _ icon: String, _ title: String, _ hint: String, _ keys: String) -> some View {
        Button { select(d) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 25).foregroundStyle(Folio.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium)); Text(hint).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(); Text(keys).font(.caption.monospaced()).foregroundStyle(.secondary)
            }.padding(8).contentShape(.rect)
                .background(hovered == d ? Folio.wash : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).onHover { if $0 { hovered = d } else if hovered == d { hovered = nil } }
    }
}
