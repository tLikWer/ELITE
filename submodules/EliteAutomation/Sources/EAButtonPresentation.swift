import Foundation

public extension EAButton {
    /// Resolve presentation in one place for chat rendering, action results and previews.
    /// Runtime changes never replace the user's editable base appearance.
    func resolvingAppearance(variables: [String: EAValue] = [:]) -> EAButton {
        var button = self
        if let value = self.appearance["icon"]?.string { button.icon = value }
        if let value = self.appearance["title"]?.string { button.title = value }
        if let value = self.appearance["color"]?.string { button.color = value }
        if let value = self.appearance["background"]?.string { button.background = value }
        if let value = self.appearance["badge"]?.string { button.badge = value }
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
