import AppKit
import DollyShared
import DollyCore
import SwiftUI
import UniformTypeIdentifiers

/// Second step: name, look and data of a clone. The same screen edits a finished one.
struct EditorView: View {
    @EnvironmentObject var store: ShortcutStore
    @Binding var spec: ShortcutSpec
    let delete: () -> Void

    @State private var baseIcon: NSImage?
    @State private var appInfo: AppInfo?
    @State private var error: String?
    @State private var showsForm = false
    @State private var showsAdvanced = false
    @State private var confirmErase = false
    @State private var dragStart: CGPoint?

    private var bundle: URL? { store.bundle(spec.id) }
    private var hasTag: Bool { !spec.label.text.trimmingCharacters(in: .whitespaces).isEmpty }
    /// The original's name as Finder shows it.
    private var title: String {
        let name = FileManager.default.displayName(atPath: spec.targetPath)
        return spec.kind == .app ? name.replacingOccurrences(of: ".app", with: "") : name
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 32) {
                preview.frame(width: 180)
                VStack(alignment: .leading, spacing: 24) {
                    group(L("Имя")) {
                        TextField(L("Имя клона"), text: $spec.name).textFieldStyle(.roundedBorder).controlSize(.large).labelsHidden()
                    }
                    group(L("Цвет иконки")) {
                        ColorRow(title: L("Цвет иконки"), presets: Self.tints, value: $spec.tint, original: baseIcon)
                    }
                    tagSection
                    if spec.kind == .app { dataSection }
                    warnings
                    Divider()
                    DisclosureGroup(isExpanded: $showsAdvanced) { advanced.padding(.top, 12) } label: {
                        disclosureLabel(L("Дополнительно"), isExpanded: $showsAdvanced).fontWeight(.semibold)
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .navigationTitle(spec.name.isEmpty ? L("Новый клон") : spec.name)
        .onAppear(perform: refreshTarget)
        .onChange(of: spec.targetPath) { refreshTarget() }
        .onChange(of: spec.customIconPath) { refreshTarget() }
        .onChange(of: spec) { error = nil }
    }

    // MARK: Preview

    private static let previewSide = 170.0 // the artwork inside is 80% of it

    private var preview: some View {
        VStack(spacing: 12) {
            Image(nsImage: IconRenderer.renderImage(spec, size: 340, base: baseIcon))
                .resizable()
                .frame(width: Self.previewSide, height: Self.previewSide)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2).onChanged(dragTag).onEnded { _ in dragStart = nil })
                .onDrop(of: [.fileURL], isTargeted: nil, perform: dropIcon)
                .focusable(hasTag)
                .onMoveCommand(perform: nudgeTag)
                .help(L("Бирку можно перетащить. Своя картинка: бросьте файл сюда."))
                .accessibilityLabel(L("Иконка клона"))
            VStack(spacing: 4) {
                Text(spec.name.isEmpty ? L("Без имени") : spec.name).font(.title3.weight(.semibold))
                Text(bundle != nil ? L("Клон %@", title) : spec.kind == .app && spec.launchMode == .dock ? L("Так выглядит в Dock") : L("Так выглядит в Finder"))
                    .font(.callout).foregroundStyle(.secondary)
                if hasTag {
                    if spec.label.x == IconLabel.homeX, spec.label.y == IconLabel.homeY {
                        Text(L("Бирку можно перетащить")).font(.callout).foregroundStyle(.secondary)
                    } else {
                        Button(L("Вернуть бирку на место")) { (spec.label.x, spec.label.y) = (IconLabel.homeX, IconLabel.homeY) }
                            .buttonStyle(.link).font(.callout)
                    }
                }
            }
            .multilineTextAlignment(.center)
            if let bundle {
                VStack(spacing: 8) {
                    Button { run(bundle) } label: { Text(L("Запустить")).frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button { NSWorkspace.shared.activateFileViewerSelecting([bundle]) } label: { Text(L("Показать в Finder")).frame(maxWidth: .infinity) }
                    Button(L("Удалить клон…"), role: .destructive, action: delete)
                        .buttonStyle(.plain).foregroundStyle(.red).padding(.top, 8)
                }
                .controlSize(.large)
            }
        }
    }

    private func moveTag(x: Double, y: Double) {
        let place = TagGeometry(spec.label).clamp(x: abs(x - 0.5) < 0.04 ? 0.5 : x, y: y)
        (spec.label.x, spec.label.y) = (place.x, place.y)
    }

    private func dragTag(_ drag: DragGesture.Value) {
        guard hasTag else { return }
        let start = dragStart ?? CGPoint(x: spec.label.x, y: spec.label.y), side = Self.previewSide * 0.8
        dragStart = start
        moveTag(x: start.x + drag.translation.width / side, y: start.y + drag.translation.height / side)
    }

    private func nudgeTag(_ direction: MoveCommandDirection) {
        guard hasTag else { return }
        let step: (Double, Double)
        switch direction {
        case .left: step = (-0.05, 0)
        case .right: step = (0.05, 0)
        case .up: step = (0, -0.05)
        case .down: step = (0, 0.05)
        @unknown default: return
        }
        moveTag(x: spec.label.x + step.0, y: spec.label.y + step.1)
    }

    private func dropIcon(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            DispatchQueue.main.async { spec.customIconPath = url.path }
        }
        return true
    }

    // MARK: Tag

    private static var tints: [ColorRow.Preset] { [
        .init(0xC62828, L("Красная")), .init(0xD9730D, L("Оранжевая")), .init(0x1F8A4C, L("Зелёная")),
        .init(0x1565C8, L("Синяя")), .init(0x7A35B0, L("Фиолетовая")), .init(0x6B6B70, L("Серая")),
    ] }
    private static var plates: [ColorRow.Preset] { [
        .init(0xFFD60A, L("Жёлтый фон")), .init(0xC9372C, L("Красный фон")), .init(0x1E7A46, L("Зелёный фон")),
        .init(0x0A5FD0, L("Синий фон")), .init(0x3A3A40, L("Чёрный фон")),
    ] }
    private static var inks: [ColorRow.Preset] { [
        .init(0xFFFFFF, L("Белый текст")), .init(0x1D1D1F, L("Чёрный текст")), .init(0xFFD60A, L("Жёлтый текст")),
    ] }

    private var tagSection: some View {
        group(L("Бирка на иконке")) {
            TextField(L("Бирка на иконке"), text: $spec.label.text, prompt: Text(L("Без бирки")))
                .textFieldStyle(.roundedBorder).controlSize(.large).labelsHidden()
            if hasTag {
                row(L("Фон")) {
                    ColorRow(title: L("Фон бирки"), presets: Self.plates, value: opaque($spec.label.backgroundColor))
                        .disabled(!spec.label.showBackground).opacity(spec.label.showBackground ? 1 : 0.4)
                }
                row(L("Текст")) { ColorRow(title: L("Текст бирки"), presets: Self.inks, value: opaque($spec.label.textColor)) }
                DisclosureGroup(isExpanded: $showsForm) { TagFormEditor(label: $spec.label).padding(.top, 8) } label: {
                    HStack {
                        disclosureLabel(L("Форма бирки"), isExpanded: $showsForm)
                        Text(TagFormEditor.name(spec.label)).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func opaque(_ color: Binding<RGBA>) -> Binding<RGBA?> {
        Binding(get: { color.wrappedValue }, set: { if let new = $0 { color.wrappedValue = new } })
    }

    // MARK: Data

    private var dataMode: DataMode { AppInspector.resolve(spec.dataMode, for: appInfo) }

    private var dataSection: some View {
        let canSeparate = appInfo.map { $0.engine != .native } ?? false
        return group(L("Вход и данные")) {
            HStack(alignment: .top, spacing: 10) {
                ChoiceCard(title: L("Отдельные"),
                           text: canSeparate || dataMode != .none ? L("Другой аккаунт, оба открыты сразу.") : L("%@ не умеет хранить данные отдельно.", title),
                           isOn: dataMode != .none) { if dataMode == .none { spec.dataMode = .automatic } }
                    .disabled(!canSeparate && dataMode == .none)
                ChoiceCard(title: L("Общие"),
                           text: spec.launchMode == .system ? L("Те же данные. В Dock будет обычная иконка.") : L("Тот же аккаунт, другие только имя и иконка."),
                           isOn: dataMode == .none) { spec.dataMode = .none }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var warnings: some View {
        if spec.needsAppKind {
            HStack {
                warning(L("Выбрано приложение, но клон этого типа не запустит его отдельный экземпляр."))
                Button(L("Исправить")) { spec.kind = .app }
            }
        } else if !FileManager.default.fileExists(atPath: (spec.targetPath as NSString).expandingTildeInPath) {
            warning(L("Оригинал не найден: %@. Укажите новый путь в «Дополнительно».", spec.targetPath))
        } else if spec.kind == .app, appInfo == nil {
            warning(L("Это не похоже на приложение: %@", spec.targetPath))
        } else if appInfo?.isPlatformApp == false, appInfo?.isSandboxed == true, spec.launchMode == .dock {
            warning(L("Это приложение работает в песочнице, и клон может не запуститься. Тогда выберите «Системный запуск» в «Дополнительно»."))
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
    }

    // MARK: Advanced

    private var advanced: some View {
        VStack(alignment: .leading, spacing: 16) {
            path(spec.kind.targetTitle, $spec.targetPath, prompt: "") {
                spec.kind == .app ? Panels.open(types: [.application], directory: URL(fileURLWithPath: "/Applications"))
                    : Panels.open(directories: spec.kind == .file, files: true)
            }
            path(L("Своя картинка для иконки"), $spec.customIconPath, prompt: L("Иконка оригинала")) { Panels.open(types: [.image, .icns, .application]) }
            if spec.kind == .file {
                path(L("Открывать в"), $spec.openWithAppPath, prompt: L("Программа по умолчанию")) {
                    Panels.open(types: [.application], directory: URL(fileURLWithPath: "/Applications"))
                }
            } else {
                field(L("Аргументы запуска")) { TextField("", text: $spec.argumentsText, prompt: Text(L("--flag \"значение с пробелами\"")), axis: .vertical) }
                field(L("Переменные окружения")) { TextField("", text: $spec.environmentText, prompt: Text(L("KEY=value; OTHER=\"с пробелами\"")), axis: .vertical) }
            }
            if spec.kind == .command {
                path(L("Рабочая папка"), $spec.workingDirectory, prompt: L("Не задана")) { Panels.open(directories: true) }
            }
            if spec.kind == .app { dataOptions; launchOptions }
            field(L("Переопределения Info.plist")) {
                TextField("", text: $spec.infoPlistOverridesText, prompt: Text("LSUIElement=1; NSAppSleepDisabled=true"), axis: .vertical)
            }
            path(L("Где лежит клон"), $spec.outputDirectory, prompt: ShortcutSpec.defaultOutputDirectory) { Panels.open(directories: true, canCreate: true) }
        }
        .textFieldStyle(.roundedBorder)
    }

    @ViewBuilder
    private var dataOptions: some View {
        field(L("Разделение данных")) {
            Picker(L("Разделение данных"), selection: $spec.dataMode) {
                Text(L("Автоматически (%@)", AppInspector.resolve(.automatic, for: appInfo).title)).tag(DataMode.automatic)
                Text(L("Без разделения")).tag(DataMode.none)
                Text(L("Подмена HOME")).tag(DataMode.homeOverride)
                Text("Chromium / Electron (--user-data-dir)").tag(DataMode.chromium)
                Text("Firefox (-profile)").tag(DataMode.firefox)
            }
            .labelsHidden()
            if dataMode == .homeOverride {
                caption(L("Папка пользователя у приложения будет своя, но связка ключей «Вход» ему недоступна: сохранять пароли и оставаться в аккаунте оно может не суметь."))
            }
        }
        if dataMode != .none {
            path(L("Папка данных"), $spec.dataPath, prompt: dataPath) { Panels.open(directories: true, canCreate: true) }
            HStack {
                Button(L("Показать данные в Finder")) { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dataPath) }
                Button(L("Стереть данные…")) { confirmErase = true }
            }
            .disabled(!FileManager.default.fileExists(atPath: dataPath))
            .confirmationDialog(L("Переместить папку данных в Корзину?"), isPresented: $confirmErase) {
                Button(L("В Корзину"), role: .destructive) { NSWorkspace.shared.recycle([URL(fileURLWithPath: dataPath)]) }
            } message: {
                Text(dataPath + "\n" + L("Сначала закройте клон. Папку можно будет вернуть из Корзины."))
            }
        }
    }

    @ViewBuilder
    private var launchOptions: some View {
        let strategy = ShortcutBuilder.resolveStrategy(spec.bundleStrategy, for: appInfo)
        field(L("Способ запуска")) {
            Picker(L("Способ запуска"), selection: $spec.launchMode) {
                Text(L("Со своей иконкой в Dock")).tag(AppLaunchMode.dock)
                Text(L("Системный запуск")).tag(AppLaunchMode.system)
            }
            .labelsHidden()
            .disabled(appInfo?.isPlatformApp == true && spec.launchMode == .system)
            if spec.launchMode == .system {
                caption(appInfo?.isPlatformApp == true ? L("macOS не разрешает системным приложениям Apple другой способ.")
                        : L("macOS открывает сам оригинал с вашими параметрами. В Dock будет его обычная иконка."))
                Toggle(L("Открывать ещё один экземпляр, если приложение уже запущено"), isOn: $spec.newInstance)
            }
        }
        if spec.launchMode == .dock {
            field(L("Сборка клона")) {
                Picker(L("Сборка клона"), selection: $spec.bundleStrategy) {
                    Text(L("Автоматически (%@)", ShortcutBuilder.resolveStrategy(.automatic, for: appInfo).title)).tag(BundleStrategy.automatic)
                    Text(L("Ссылки на оригинал")).tag(BundleStrategy.symlink)
                    Text(L("Копия APFS внутри клона")).tag(BundleStrategy.clone)
                }
                .labelsHidden()
                if strategy == .clone, !ShortcutBuilder.sameVolume(URL(fileURLWithPath: spec.targetPath),
                                                                 URL(fileURLWithPath: (spec.outputDirectory as NSString).expandingTildeInPath)) {
                    caption(L("Приложение и клон на разных дисках: копия займёт столько же места, сколько оригинал."))
                }
                Toggle(L("Оставить Bundle ID оригинала"), isOn: $spec.keepBundleIdentifier)
                Toggle(L("Показывать в «Открыть в программе» и принимать ссылки"), isOn: $spec.openWithPassthrough)
            }
        }
    }

    // MARK: Bottom bar

    @ViewBuilder
    private var bar: some View {
        let isBuilt = bundle != nil, isNew = store.newClone?.id == spec.id, changed = store.hasChanges(spec.id)
        let outdated = store.outdated[spec.id]
        if !isBuilt || changed || outdated != nil || error != nil {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 10) {
                    if let problem = error ?? parseError {
                        Label(problem, systemImage: "xmark.octagon.fill").foregroundStyle(.red).textSelection(.enabled)
                    } else if changed, isBuilt {
                        Text(L("Клон пока работает по-старому."))
                    } else if let outdated {
                        Text(L("Оригинал обновился: %1$@ → %2$@.", outdated.oldVersion, outdated.newVersion))
                    }
                    Spacer()
                    if isNew || changed {
                        Button(L("Отменить")) { store.discard(spec.id) }
                    }
                    Button(isBuilt ? L("Обновить клон") : L("Создать клон"), action: apply)
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .disabled(ShortcutSpec.safeFileName(spec.name).isEmpty || spec.targetPath.isEmpty || parseError != nil || spec.needsAppKind || store.busy != nil)
                }
                .controlSize(.large)
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
            }
            .background(isBuilt ? AnyShapeStyle(Color.yellow.opacity(0.15)) : AnyShapeStyle(.clear))
            .background(.bar)
        }
    }

    private func apply() {
        Task { do { try await store.applyRestarting(spec.id) } catch { self.error = error.localizedDescription } }
    }

    private func run(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, failure in
            if let failure { DispatchQueue.main.async { error = failure.localizedDescription } }
        }
    }

    private var parseError: String? {
        do {
            if spec.kind != .file {
                _ = try Parsers.parseEnvironment(spec.environmentText)
                _ = try Parsers.splitArguments(spec.argumentsText)
            }
            _ = try Parsers.parsePlistOverrides(spec.infoPlistOverridesText)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Helpers

    private func refreshTarget() {
        appInfo = spec.kind == .app ? AppInspector.inspect((spec.targetPath as NSString).expandingTildeInPath) : nil
        baseIcon = IconRenderer.baseIcon(for: spec)
    }

    private var dataPath: String { store.shortcuts.dataPath(for: spec) }

    private func group(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).fontWeight(.semibold)
            content()
        }
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 0) {
            Text(title).foregroundStyle(.secondary).frame(width: 60, alignment: .leading)
            content()
        }
    }

    /// Makes the whole title clickable, not just the arrow.
    private func disclosureLabel(_ title: String, isExpanded: Binding<Bool>) -> some View {
        Text(title).contentShape(Rectangle()).onTapGesture { withAnimation { isExpanded.wrappedValue.toggle() } }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            content()
        }
    }

    private func path(_ title: String, _ value: Binding<String>, prompt: String, choose: @escaping () -> URL?) -> some View {
        field(title) {
            HStack {
                TextField(title, text: value, prompt: Text(prompt)).labelsHidden()
                Button(L("Выбрать…")) { if let url = choose() { value.wrappedValue = url.path } }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// Shape of the tag: ready-made silhouettes and fine tuning.
struct TagFormEditor: View {
    @Binding var label: IconLabel

    private static var shapes: [(name: String, form: TagForm)] { [
        (L("Ушная бирка"), TagForm()),
        (L("Круглая с ушком"), TagForm(corners: TagForm.circle)),
        (L("Пятиугольная с ушком"), TagForm(corners: 5, rounding: 30)),
        (L("Прямоугольная"), TagForm(ear: false)),
        (L("Круглая"), TagForm(ear: false, corners: TagForm.circle)),
        (L("Треугольная"), TagForm(ear: false, corners: 3, rounding: 30)),
    ] }

    static func name(_ label: IconLabel) -> String {
        guard label.showBackground else { return L("Без фона") }
        let form = label.form
        return shapes.first { $0.form.ear == form.ear && $0.form.corners == form.corners }?.name ?? (form.ear ? L("Своя, с ушком") : L("Своя"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(Self.shapes, id: \.name) { shape in
                    let isOn = Self.name(label) == shape.name
                    Button {
                        label.showBackground = true
                        (label.form.ear, label.form.corners, label.form.rounding) = (shape.form.ear, shape.form.corners, shape.form.rounding)
                    } label: {
                        Silhouette(form: shape.form).fill(Color.primary.opacity(0.8)).padding(9)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(isOn ? Color.accentColor.opacity(0.15) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(isOn ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1.5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(shape.name)
                    .accessibilityLabel(shape.name)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            Toggle(L("Фон бирки"), isOn: $label.showBackground)
            Group {
                Toggle(L("Ушко"), isOn: $label.form.ear)
                slider(L("Углы"), Binding(get: { Double(label.form.corners) }, set: { label.form.corners = Int($0.rounded()) }),
                       3...Double(TagForm.circle), step: 1, text: label.form.corners == TagForm.circle ? L("круг") : "\(label.form.corners)")
                slider(L("Скругление"), $label.form.rounding, 0...100, text: "\(Int(label.form.rounding))%")
                    .disabled(label.form.corners == TagForm.circle)
            }
            .disabled(!label.showBackground)
            slider(L("Размер"), $label.form.size, 60...250, text: "\(Int(label.form.size))%")
            slider(L("Поворот"), $label.form.rotation, -180...180, text: "\(Int(label.form.rotation))°")
        }
        .padding(14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double? = nil, text: String) -> some View {
        HStack(spacing: 12) {
            Text(title).frame(width: 90, alignment: .leading)
            Group {
                if let step { Slider(value: value, in: range, step: step) } else {
                    Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: range)
                }
            }
            .accessibilityLabel(title)
            .accessibilityValue(text)
            Text(text).foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}

private struct Silhouette: Shape {
    let form: TagForm
    func path(in rect: CGRect) -> Path {
        var label = IconLabel()
        label.text = "🐑"
        label.form = form
        return Path(TagGeometry(label).silhouette(in: rect))
    }
}

/// A radio button with an explanation.
private struct ChoiceCard: View {
    let title: String, text: String, isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").foregroundStyle(isOn ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isOn ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension ShortcutKind {
    var targetTitle: String {
        switch self {
        case .app: return L("Оригинал")
        case .file: return L("Файл или папка")
        case .command: return L("Исполняемый файл или скрипт")
        }
    }
}

extension BundleStrategy {
    var title: String {
        switch self {
        case .automatic: return L("авто")
        case .symlink: return L("ссылки")
        case .clone: return L("копия APFS")
        }
    }
}

extension DataMode {
    var title: String {
        switch self {
        case .automatic: return L("авто")
        case .none: return L("без разделения")
        case .homeOverride: return L("подмена HOME")
        case .chromium: return "--user-data-dir"
        case .firefox: return L("профиль Firefox")
        }
    }
}
