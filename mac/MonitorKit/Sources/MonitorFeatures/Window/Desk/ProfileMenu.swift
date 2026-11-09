import MonitorDesign
import SwiftUI

// ═══════════════════════════════════════════════════════════════════════════════
// Меню «···» карточки профиля (владелец 09.11.2026): «Запомнить сюда, как всё стоит сейчас», «Переименовать…» и «Удалить профиль» —
// вопрос «Удалить?» тут же, в меню. Своё, без `Menu(`/`Picker(` (lint) и без системного поповера: поповер — отдельное окно, у
// невидимого окна тестов оно вышло бы на экран владельца, а его пункты нельзя нажать настоящим нажатием. Поэтому меню рисует сама
// страница поверх своего содержимого (`profileMenuHost`): под меню — прозрачная «ловушка» во всю страницу, нажатие мимо меню его
// закрывает (как у системного меню, это нажатие никуда больше не идёт); Esc — тоже. Где меню, страница узнаёт по «якорю» кнопки «···»
// (`profileMenuAnchor`): под ней, правым краем к её правому краю, не вылезая за страницу; внизу места нет — над кнопкой.
// ═══════════════════════════════════════════════════════════════════════════════

/// Где на странице стоят кнопки «···» карточек профилей (по номеру профиля).
struct ProfileMenuAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Эта кнопка открывает меню профиля `id`: меню встанет под ней.
    func profileMenuAnchor(_ id: String) -> some View {
        anchorPreference(key: ProfileMenuAnchors.self, value: .bounds) { [id: $0] }
    }

    /// Страница рисует поверх себя меню «···» открытого профиля (`AppModel.profileMenu`).
    func profileMenuHost(model: AppModel) -> some View {
        modifier(ProfileMenuHost(model: model))
    }
}

private struct ProfileMenuHost: ViewModifier {
    let model: AppModel
    /// Высота меню — по его настоящей высоте (вопрос «Удалить?» выше пунктов): решает, хватит ли места под кнопкой.
    @State private var menuHeight: CGFloat = 132

    func body(content: Content) -> some View {
        content.overlayPreferenceValue(ProfileMenuAnchors.self) { anchors in
            if let id = model.profileMenu, let anchor = anchors[id], let item = model.arrangements.first(where: { $0.id == id }) {
                GeometryReader { proxy in
                    let button = proxy[anchor]
                    let origin = ProfileMenu.origin(below: button, menuHeight: menuHeight, in: proxy.size)
                    ZStack(alignment: .topLeading) {
                        // Нажатие мимо меню закрывает его (и только это: дальше нажатие не идёт, как у системного меню).
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { model.closeProfileMenu() }
                            .accessibilityHidden(true)
                        ProfileMenu(model: model, item: item)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { menuHeight = $0 }
                            .offset(x: origin.x, y: origin.y)
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
            }
        }
    }
}

/// Само меню: пункты или вопрос «Удалить профиль?».
struct ProfileMenu: View {
    let model: AppModel
    let item: ArrangementInfo

    static let width: CGFloat = 284

    /// Тексты меню — одним местом (их проверяет глоссарий).
    static let rememberIntoTitle = "Запомнить сюда, как всё стоит сейчас"
    static let renameTitle = "Переименовать…"
    static let deleteTitle = "Удалить профиль"
    static func question(_ name: String) -> String { "Удалить профиль «\(name)»?" }

    /// Левый верхний угол меню: под кнопкой «···» (зазор 4), правым краем к её правому краю, в пределах страницы с полями 8; внизу
    /// места нет — над кнопкой.
    static func origin(below button: CGRect, menuHeight: CGFloat, in size: CGSize) -> CGPoint {
        let margin: CGFloat = 8
        let x = min(max(button.maxX - width, margin), max(margin, size.width - width - margin))
        var y = button.maxY + 4
        if y + menuHeight > size.height - margin, button.minY - 4 - menuHeight >= margin {
            y = button.minY - 4 - menuHeight
        }
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        let asking = model.pendingArrangementDeletion == item.id
        VStack(alignment: .leading, spacing: 0) {
            if asking {
                question
            } else {
                items
            }
        }
        .padding(5)
        .frame(width: Self.width, alignment: .leading)
        .modifier(MenuSurface())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Профиль «\(item.name)»")
        .registerFrame("profile.menu")
    }

    @ViewBuilder
    private var items: some View {
        let busy = model.activity != nil
        ProfileMenuRow(title: Self.rememberIntoTitle) { model.rememberIntoFromMenu(item.id) }
            .disabled(busy || !model.canSaveNewArrangement)
            .help(model.newProfileHint ?? "Выбрать этот профиль, не двигая окна, и запомнить в него мониторы и окна")
            .registerFrame("profile.menu.rememberInto")
        ProfileMenuRow(title: Self.renameTitle) { model.renameFromMenu(item.id) }
            .disabled(busy)
            .registerFrame("profile.menu.rename")
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        ProfileMenuRow(title: Self.deleteTitle, destructive: true) { model.requestArrangementDeletion(item.id) }
            .disabled(busy)
            .registerFrame("profile.menu.delete")
        // Esc закрывает меню (у вопроса «Удалить?» своя «Отмена» с Esc).
        Button("") { model.closeProfileMenu() }
            .keyboardShortcut(.cancelAction)
            .buttonStyle(.plain)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }

    /// «Удалить профиль «Работа»?» и кнопки под ним: «Удалить» левее, «Отмена» у правого края. Сразу после вопроса «Удалить» не
    /// принимается (двойной щелчок по «Удалить профиль» профиль не сотрёт: модель молчит первые мгновения).
    private var question: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Self.question(item.name))
                .font(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .registerFrame("profile.menu.question")
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Удалить", role: .destructive) { model.confirmArrangementDeletionTapped() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.red)
                    .disabled(!model.canConfirmArrangementDeletion)
                    .registerFrame("profile.menu.confirmDelete")
                Button("Отмена") { model.cancelArrangementDeletion() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    .registerFrame("profile.menu.cancelDelete")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
    }
}

/// Пункт меню: строка во всю ширину, при наведении — заливка цветом акцента и белый текст (у «Удалить профиль» — красным), как в
/// системном меню.
private struct ProfileMenuRow: View {
    let title: String
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ProfileMenuRowStyle(destructive: destructive))
    }
}

private struct ProfileMenuRowStyle: ButtonStyle {
    let destructive: Bool

    func makeBody(configuration: Configuration) -> some View {
        ProfileMenuRowBody(configuration: configuration, destructive: destructive)
    }
}

private struct ProfileMenuRowBody: View {
    let configuration: ButtonStyleConfiguration
    let destructive: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let lit = (hovering || configuration.isPressed) && isEnabled
        let tint: Color = destructive ? .red : .accentColor
        configuration.label
            .foregroundStyle(lit ? AnyShapeStyle(Color.white) : (destructive ? AnyShapeStyle(Palette.redText) : AnyShapeStyle(.primary)))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(lit ? tint : Color.clear))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovering = $0 }
    }
}

/// Подложка меню — плотная, как у системного меню: ровная заливка, тонкий край и тень от меню целиком (`compositingGroup`).
private struct MenuSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let dark = scheme == .dark
        content
            .background(shape.fill(dark ? Color(hex: 0x2C2D31) : Color.white))
            .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1).allowsHitTesting(false))
            .compositingGroup()
            .shadow(color: .black.opacity(dark ? 0.45 : 0.16), radius: 14, y: 6)
    }
}
