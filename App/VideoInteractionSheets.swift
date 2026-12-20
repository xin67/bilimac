import SwiftUI
import BiliAPI
import BiliDesign

struct CoinActionSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let existingCoinCount: Int
    let onSubmit: @MainActor (Int, Bool) async -> Bool

    @State private var selectedCoins: Int = 1
    @State private var alsoLike: Bool = true
    @State private var isSubmitting = false

    private var remainingAllowed: Int {
        max(0, 2 - existingCoinCount)
    }

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "给视频投币", subtitle: title) {
                dismiss()
            }

            Divider().opacity(0.4)

            VStack(alignment: .leading, spacing: BiliSpacing.md) {
                if remainingAllowed == 0 {
                    Text("你已为本视频投满 2 枚硬币。")
                        .biliFont(.body)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, BiliSpacing.sm)
                } else {
                    Picker("投币数量", selection: $selectedCoins) {
                        Text("投 1 枚硬币").tag(1)
                        if remainingAllowed >= 2 {
                            Text("投 2 枚硬币").tag(2)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("同时点赞支持 UP 主", isOn: $alsoLike)
                        .biliFont(.rowTitle)
                }

                HStack {
                    Spacer()
                    Button("取消") {
                        dismiss()
                    }
                    .buttonStyle(.bordered)

                    Button {
                        Task {
                            isSubmitting = true
                            let succeeded = await onSubmit(selectedCoins, alsoLike)
                            isSubmitting = false
                            if succeeded {
                                dismiss()
                            }
                        }
                    } label: {
                        if isSubmitting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("确认投币")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSubmitting || remainingAllowed == 0)
                }
            }
            .padding(BiliSpacing.md)
        }
        .frame(width: 380)
        .onAppear {
            if remainingAllowed == 1 {
                selectedCoins = 1
            }
        }
    }
}

struct FavFolderPickerSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let folders: [FavFolderMembership]
    let isLoading: Bool
    let errorMessage: String?
    let onReload: @MainActor () async -> Void
    let onSave: @MainActor ([Int64], [Int64]) async -> Bool
    var onCreateFolder: (@MainActor (String, Bool) async -> FavFolder?)? = nil

    @State private var selectedIDs: Set<Int64> = []
    @State private var initialIDs: Set<Int64> = []
    @State private var isSaving = false
    @State private var didSeedSelection = false
    @State private var isShowingQuickCreate = false
    @State private var quickFolderTitle = ""
    @State private var quickFolderIsPublic = true
    @State private var isCreatingFolder = false
    @State private var quickCreateError: String?

    var body: some View {
        VStack(spacing: 0) {
            BiliSheetHeader(title: "选择收藏夹", subtitle: title) {
                dismiss()
            }

            Divider().opacity(0.4)

            VStack(alignment: .leading, spacing: BiliSpacing.md) {
                if onCreateFolder != nil {
                    VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                        HStack {
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    isShowingQuickCreate.toggle()
                                    quickCreateError = nil
                                }
                            } label: {
                                Label(
                                    isShowingQuickCreate ? "收起新建收藏夹" : "快速新建收藏夹",
                                    systemImage: isShowingQuickCreate ? "chevron.up" : "folder.badge.plus"
                                )
                                .biliFont(.controlLabel)
                            }
                            .biliGlassButton()
                            .controlSize(.small)
                            Spacer()
                        }

                        if isShowingQuickCreate {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    TextField("输入新收藏夹名称…", text: $quickFolderTitle)
                                        .textFieldStyle(.roundedBorder)
                                    Toggle("公开", isOn: $quickFolderIsPublic)
                                        .toggleStyle(.checkbox)
                                        .fixedSize()
                                    Button {
                                        Task { await createQuickFolder() }
                                    } label: {
                                        if isCreatingFolder {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text("创建")
                                        }
                                    }
                                    .biliGlassButton(prominent: true)
                                    .controlSize(.small)
                                    .disabled(quickFolderTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreatingFolder)
                                }
                                if let quickCreateError {
                                    Text(quickCreateError)
                                        .biliFont(.meta)
                                        .foregroundStyle(.red)
                                }
                            }
                            .padding(10)
                            .biliCardSurface(cornerRadius: BiliRadius.control)
                        }
                    }
                }

                Group {
                    if isLoading && folders.isEmpty {
                        VStack(spacing: BiliSpacing.sm) {
                            ProgressView()
                            Text("正在加载收藏夹…")
                                .biliFont(.body)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 160)
                    } else if let errorMessage, folders.isEmpty {
                        VStack(spacing: BiliSpacing.sm) {
                            Text(errorMessage)
                                .biliFont(.body)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("重试") {
                                Task { await onReload() }
                            }
                            .biliGlassButton()
                        }
                        .frame(maxWidth: .infinity, minHeight: 160)
                    } else if folders.isEmpty {
                        ContentUnavailableView("暂无可用收藏夹", systemImage: "star")
                            .frame(minHeight: 160)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: BiliSpacing.sm) {
                                ForEach(folders) { folder in
                                    Toggle(isOn: Binding(
                                        get: { selectedIDs.contains(folder.id) },
                                        set: { isOn in
                                            if isOn {
                                                selectedIDs.insert(folder.id)
                                            } else {
                                                selectedIDs.remove(folder.id)
                                            }
                                        }
                                    )) {
                                        HStack {
                                            Text(folder.title)
                                                .biliFont(.rowTitle)
                                            Spacer()
                                            Text("\(folder.mediaCount) 个内容")
                                                .biliFont(.metric)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .biliScrollEdgeEffect(.soft)
                        .frame(minHeight: 160, maxHeight: 260)
                    }
                }

                HStack {
                    Spacer()
                    Button("取消") {
                        dismiss()
                    }
                    .biliGlassButton()

                    Button {
                        let addIDs = Array(selectedIDs.subtracting(initialIDs)).sorted()
                        let delIDs = Array(initialIDs.subtracting(selectedIDs)).sorted()
                        if addIDs.isEmpty && delIDs.isEmpty {
                            dismiss()
                            return
                        }
                        Task {
                            isSaving = true
                            let succeeded = await onSave(addIDs, delIDs)
                            isSaving = false
                            if succeeded {
                                dismiss()
                            }
                        }
                    } label: {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("保存收藏")
                        }
                    }
                    .biliGlassButton(prominent: true)
                    .disabled(isSaving || isLoading || folders.isEmpty)
                }
            }
            .padding(BiliSpacing.md)
        }
        .frame(width: 440)
        .onAppear {
            syncInitialSelectionIfNeeded()
        }
        .onChange(of: folders) { _, _ in
            syncInitialSelectionIfNeeded()
        }
    }

    private func createQuickFolder() async {
        guard let onCreateFolder else { return }
        let name = quickFolderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isCreatingFolder = true
        quickCreateError = nil
        defer { isCreatingFolder = false }
        if let created = await onCreateFolder(name, quickFolderIsPublic) {
            selectedIDs.insert(created.id)
            quickFolderTitle = ""
            isShowingQuickCreate = false
            await onReload()
        } else {
            quickCreateError = "创建失败，请检查登录状态或名称是否重复"
        }
    }

    private func syncInitialSelectionIfNeeded() {
        guard !didSeedSelection, !folders.isEmpty else { return }
        let favored = Set(folders.filter(\.isFavorited).map(\.id))
        initialIDs = favored
        selectedIDs = favored
        didSeedSelection = true
    }
}
