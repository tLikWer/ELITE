import Foundation

private func expect(_ value: @autoclosure () -> Bool, _ message: String) {
    if !value() { fatalError(message) }
}

@main
enum EliteMessageTemplateTests {
    static func main() {
        runEliteMessageTemplateTests()
        print("PASS 9 message-template manifest persistence and isolation checks")
    }
}

func runEliteMessageTemplateTests() {
    let id = UUID().uuidString.lowercased()
    let item = EliteAutomationMessageTemplate.Item(id: 1, text: "Hello 👋", content: Data([1, 2, 3]), groupingKey: 7, assets: [UUID().uuidString])
    var template = EliteAutomationMessageTemplate(id: id, name: "Personal reply", messages: [item])
    template.nextId = 2
    let data = try! JSONEncoder().encode(template)
    let restored = try! JSONDecoder().decode(EliteAutomationMessageTemplate.self, from: data)
    expect((try? restored.validate(expectedId: id)) != nil, "template manifest round trip")
    expect(restored.messages[0].text == item.text && restored.messages[0].content == item.content && restored.messages[0].assets == item.assets, "rich message metadata, text, asset references survive serialization")
    expect((try? restored.validate(expectedId: UUID().uuidString.lowercased())) == nil, "cannot bind unrelated template ID")
    template.messages.append(item)
    expect((try? template.validate(expectedId: id)) == nil, "duplicate message identity rejected")
    template.messages = [item]; template.nextId = 1
    expect((try? template.validate(expectedId: id)) == nil, "next message identity cannot overwrite existing item")
    template.nextId = 2; template.version = 2
    expect((try? template.validate(expectedId: id)) == nil, "future schema rejected instead of overwritten")
    template.version = 1; template.messages[0].assets = ["../../other-account/file"]
    expect((try? template.validate(expectedId: id)) == nil, "asset path traversal rejected")
    template.messages = (1 ... 1000).map { .init(id: Int32($0), text: "\($0)", content: Data(), groupingKey: nil, assets: []) }; template.nextId = 1001
    expect((try? template.validate(expectedId: id)) != nil, "no arbitrary template message count restriction")
    template.messages = []; template.nextId = 1001
    expect((try? template.validate(expectedId: id)) != nil, "deleted messages do not reuse identities")
}
