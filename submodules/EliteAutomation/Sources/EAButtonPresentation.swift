import Foundation

public extension EAButton {
    /// The resolved button supplies the same trigger inputs to the editor and chat.
    func pressValues(gesture: String) -> [String: EAValue] {
        ["buttonId": .text(self.id), "buttonState": .text(self.state.rawValue), "gesture": .text(gesture)]
    }

    /// Resolve presentation in one place for chat rendering, action results and previews.
    /// Runtime changes never replace the user's editable base appearance.
    func resolvingAppearance(variables: [String: EAValue] = [:]) -> EAButton {
        var button = self
        if let value = self.appearance["icon"]?.string { button.icon = value }
        if let value = self.appearance["title"]?.string { button.title = value }
        if let value = self.appearance["color"]?.string { button.color = value }
        if let value = self.appearance["background"]?.string { button.background = value }
        if let value = self.appearance["badge"]?.string { button.badge = value }
        if let opacity = self.appearance["opacity"]?.number, (0...1).contains(opacity) { button.opacity = opacity }
        if let value = self.appearance["visible"]?.bool { button.visible = value }
        if let value = self.appearance["enabled"]?.bool { button.enabled = value }
        if case let .list(values)? = self.appearance["gradient"] { button.gradient = values.compactMap(\.string) }
        if let value = self.appearance["state"]?.string.flatMap(EAButtonState.init(rawValue:)) { button.state = value }
        if self.appearance["bindAnonymous"]?.bool == true, button.state == .normal || button.state == .active, let enabled = variables["anonymous"]?.bool {
            button.icon = enabled ? "eye.slash" : "eye"
            button.color = enabled ? "#ff3b30" : "#8e8e93"
            button.state = enabled ? .active : .normal
        }
        return button
    }
}

public extension EABlock {
    /// Expand the editor shortcut into normal editable blocks.
    static func settingToggle(key: String) -> EABlock {
        func branch(enabled: Bool, icon: String) -> [EABlock] {
            let setting = key == "anonymous"
                ? EABlock(kind: .action, component: "anonymous.set", parameters: ["enabled": .literal(.bool(enabled))])
                : EABlock(kind: .action, component: "elite.setting.set", parameters: ["setting": .literal(.text(key)), "value": .literal(.bool(enabled))])
            return [setting, EABlock(kind: .action, component: "button.setIcon", parameters: ["value": .literal(.text(icon))])]
        }
        return EABlock(kind: .condition, children: branch(enabled: false, icon: key == "anonymous" ? "eye" : "circle"),
                       otherwise: branch(enabled: true, icon: key == "anonymous" ? "eye.slash" : "checkmark.circle.fill"),
                       condition: .compare(.variable(key == "anonymous" ? key : "elite." + key), .equal, .literal(.bool(true)), caseSensitive: false))
    }
}
