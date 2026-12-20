import UIKit
import ComponentFlow
import PagerComponent
import TelegramPresentationData
import WxExpressions

final class WxPagerContentComponent: Component {
    typealias EnvironmentType = (EntityKeyboardChildEnvironment, PagerComponentChildEnvironment)
    let insert: (String) -> Void
    let recentsKey: String?
    let recentTitle: String

    init(insert: @escaping (String) -> Void, recentsKey: String?, recentTitle: String) {
        self.insert = insert
        self.recentsKey = recentsKey
        self.recentTitle = recentTitle
    }

    static func == (lhs: WxPagerContentComponent, rhs: WxPagerContentComponent) -> Bool {
        return lhs.recentsKey == rhs.recentsKey && lhs.recentTitle == rhs.recentTitle
    }

    final class View: UIScrollView {
        var component: WxPagerContentComponent?
        let header = UILabel()
        let separator = UIView()
        var insets = UIEdgeInsets.zero
        var gridWidth: CGFloat = 0
        private var buttons: [UIButton] = []
        private var recentButtons: [UIButton] = []
        private var recent: [String] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.contentInsetAdjustmentBehavior = .never
            self.alwaysBounceVertical = true
            self.showsVerticalScrollIndicator = false
            self.header.font = .systemFont(ofSize: 13, weight: .semibold)
            self.header.accessibilityTraits = .header
            self.addSubview(self.header)
            self.addSubview(self.separator)
            self.buttons = WxExpressions.codes.map { self.makeButton($0) }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func makeButton(_ code: String) -> UIButton {
            let button = UIButton(type: .custom)
            button.accessibilityLabel = code
            button.titleLabel?.font = WxExpressions.font(for: code, size: 27)
            button.setTitle(code, for: .normal)
            button.addTarget(self, action: #selector(self.selected(_:)), for: .touchUpInside)
            self.addSubview(button)
            return button
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if self.window != nil {
                self.reloadRecent()
            }
        }

        @objc private func selected(_ button: UIButton) {
            guard let code = button.currentTitle else { return }
            if let key = self.component?.recentsKey {
                let previous = UserDefaults.standard.stringArray(forKey: key) ?? []
                let updated = [code] + Array(previous.filter { $0 != code }.prefix(7))
                UserDefaults.standard.set(updated, forKey: key)
                self.reloadRecent()
            }
            self.component?.insert(code)
        }

        func reloadRecent() {
            let stored = self.component?.recentsKey.flatMap { UserDefaults.standard.stringArray(forKey: $0) } ?? []
            let codes = stored.filter { WxExpressions.codes.contains($0) }
            guard codes != self.recent else { return }
            self.recent = codes
            self.recentButtons.forEach { $0.removeFromSuperview() }
            self.recentButtons = codes.map { self.makeButton($0) }
            self.layoutGrid()
        }

        func layoutGrid() {
            let width = max(0, self.gridWidth - self.insets.left - self.insets.right - 12)
            let columns = max(1, Int(width / 44))
            let cellWidth = width / CGFloat(columns)
            let left = self.insets.left + 6
            var y = self.insets.top + 6
            func place(_ items: [UIButton]) {
                for (index, button) in items.enumerated() {
                    button.frame = CGRect(x: left + CGFloat(index % columns) * cellWidth, y: y + CGFloat(index / columns) * 48, width: cellWidth, height: 48)
                }
                y += CGFloat((items.count + columns - 1) / columns) * 48
            }
            self.header.isHidden = self.recent.isEmpty
            self.separator.isHidden = self.recent.isEmpty
            if !self.recent.isEmpty {
                self.header.frame = CGRect(x: left + 8, y: y, width: max(0, width - 16), height: 22)
                y += 22
                place(self.recentButtons)
                self.separator.frame = CGRect(x: left + 8, y: y + 4, width: max(0, width - 16), height: 0.5)
                y += 10
            }
            place(self.buttons)
            self.contentSize = CGSize(width: self.gridWidth, height: y + 6 + self.insets.bottom)
        }
    }

    func makeView() -> View {
        return View(frame: .zero)
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        let pager = environment[PagerComponentChildEnvironment.self].value
        pager.scrollToTop.connect { [weak view] in
            view?.setContentOffset(.zero, animated: true)
        }
        let theme = environment[EntityKeyboardChildEnvironment.self].value.theme
        view.component = self
        view.header.text = self.recentTitle
        view.header.textColor = theme.list.itemSecondaryTextColor
        view.separator.backgroundColor = theme.list.itemPlainSeparatorColor
        view.insets = pager.containerInsets
        view.gridWidth = availableSize.width
        view.reloadRecent()
        view.layoutGrid()
        return availableSize
    }
}
