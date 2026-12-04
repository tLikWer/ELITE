import Foundation
import EliteAutomation

extension EliteAutomationService {
    func registerComponents() {
        let triggers: [(String, String, String)] = [
            ("message.received", "Message received", "Messages"),
            ("message.sent", "My message is sent from this device", "Messages"),
            ("message.deleted", "Message deleted (known chat)", "Messages"),
            ("message.read", "Incoming message read", "Messages"),
            ("reaction.received", "Reaction received", "Messages"),
            ("chat.opened", "I open a chat", "Chats"), ("chat.closed", "I close a chat", "Chats"),
            ("chat.switched", "I switch chats", "Chats"),
            ("chat.unreadChanged", "Unread Count Changes in Open Chat", "Chats"),
            ("chat.archiveChanged", "Archive State Changes in Open Chat", "Chats"),
            ("chat.presenceChanged", "Open Chat User's Status Changes", "Chats"),
            ("profile.opened", "I open a profile", "Chats"), ("profile.closed", "I close a profile", "Chats"),
            ("chat.typingStarted", "Someone starts typing", "Chats"), ("chat.typingStopped", "Typing ends or expires", "Chats"),
            ("typing.local.started", "I start typing", "Chats"), ("typing.local.stopped", "I stop typing", "Chats"),
            ("account.profileChanged", "My profile changes", "My Profile"),
            ("account.nameChanged", "My name changes", "My Profile"),
            ("account.usernameChanged", "My username changes", "My Profile"),
            ("account.photoChanged", "My profile photo changes", "My Profile"),
            ("account.premiumChanged", "My Premium status changes", "My Profile"),
            ("call.incoming", "Incoming Call", "Calls"), ("call.outgoing", "Outgoing Call", "Calls"),
            ("call.connected", "Conversation Starts", "Calls"), ("call.ended", "Call Ends", "Calls"), ("call.missed", "Missed Incoming Call", "Calls"),
            ("account.switched", "Account Becomes Selected", "App"),
            ("app.launched", "Elite starts", "App"), ("app.foreground", "Elite becomes active", "App"),
            ("app.background", "Elite leaves foreground", "App"),
            ("connection.changed", "Connection changes", "App"), ("elite.changed", "Elite setting changes", "Elite"),
            ("theme.changed", "Theme changes", "App")
        ]
        for (id, title, category) in triggers { self.registry.register(.init(id: id, title: title, category: category, kind: .trigger)) }
        for (type, title) in [("text", "Text Message Received"), ("photo", "Photo Received"), ("video", "Video Received"), ("sticker", "Sticker Received"), ("gif", "GIF Received"), ("voice", "Voice Message Received"), ("videoMessage", "Video Message Received"), ("audio", "Audio File Received"), ("file", "File Received"), ("contact", "Contact Received"), ("location", "Location Received"), ("poll", "Poll Received"), ("dice", "Game Emoji Received"), ("game", "Game Received"), ("other", "Other Attachment Received"), ("link", "Message with a Link Received"), ("replyReceived", "Reply Received"), ("mentioned", "I Am Mentioned")] {
            self.registry.register(.init(id: "message." + type, title: title, category: "Messages", kind: .trigger))
        }
        // Scheduled work is evaluated only while the containing app has execution time.
        self.registry.register(.init(id: "schedule.due", title: "Scheduled time while Elite is open", category: "Time", kind: .trigger))
        let fields: [(String, String, EAValueType)] = [
            ("chat", "Event Chat", .chat), ("previousChat", "Previous Chat", .chat), ("chatType", "Chat Type", .text),
            ("currentChat", "Currently Open Chat", .chat), ("currentChatType", "Open Chat Type", .text), ("currentChatUser", "Open Chat User", .user),
            ("unreadCount", "Unread Messages", .number), ("isArchived", "Chat Is Archived", .boolean),
            ("presence", "Available User Status", .text), ("presenceUntil", "Online Until or Last Seen", .date),
            ("chatTitle", "Chat Name", .text), ("sender", "Message Sender", .user), ("user", "Chat User", .user),
            ("firstName", "First Name", .text), ("lastName", "Last Name", .text), ("username", "Username", .text),
            ("originalName", "Original Name", .text), ("localName", "Display Name", .text), ("isBot", "Is a Bot", .boolean),
            ("hasProfilePhoto", "Chat Has a Profile Photo", .boolean),
            ("senderFirstName", "Sender First Name", .text), ("senderLastName", "Sender Last Name", .text),
            ("senderUsername", "Sender Username", .text), ("text", "Message Text", .text), ("caption", "Caption", .text),
            ("senderIsBot", "Sender Is a Bot", .boolean),
            ("message", "Event Message", .message), ("messageId", "Message Number", .number),
            ("messageType", "Message Type", .text), ("hasMedia", "Has Media", .boolean), ("hasLink", "Has a Link", .boolean),
            ("mediaType", "Specific Message or Media Type", .text),
            ("hasMention", "Mentions Me", .boolean),
            ("textLength", "Text Length", .number), ("fileSize", "File Size", .number), ("isReply", "Is a Reply", .boolean),
            ("account", "Current Account", .text), ("currentUser", "My Profile", .user), ("buttonId", "Pressed Button", .text),
            ("buttonTitle", "Pressed Button Name", .text), ("gesture", "Button Gesture", .text), ("buttonState", "Pressed Button State", .text),
            ("profile", "My Updated Profile", .object), ("previousProfile", "My Previous Profile", .object),
            ("changedProfileFields", "Changed Profile Fields", .list),
            ("variable.name", "Changed Variable Name", .text), ("variable.value", "Changed Variable Value", .any),
            ("isContact", "Sender Is a Contact", .boolean), ("darkMode", "Dark Appearance", .boolean), ("connection", "Connection Status", .text)
        ]
        for (id, title, type) in fields { self.registry.register(.init(id: id, title: title, category: "Event", kind: .variable, output: type)) }
        for (id, title, type) in [("anonymous", "Anonymous Mode", EAValueType.boolean), ("elite.confirmCalls", "Confirm Calls", .boolean), ("elite.cleanLinks", "Clean Links", .boolean), ("elite.filterEnabled", "Word Filter", .boolean), ("elite.stopAfterVoice", "Stop After Voice", .boolean), ("elite.activityMode", "Activity Mode", .text)] {
            self.registry.register(.init(id: id, title: title, category: "Live Elite Settings", kind: .variable, output: type))
        }
        let chat = EAParameterDescriptor(id: "chat", title: "Chat", types: [.chat, .user], required: false)
        let text = EAParameterDescriptor(id: "text", title: "Message", types: [.text])
        let bool = EAParameterDescriptor(id: "enabled", title: "Enabled", types: [.boolean], defaultValue: .bool(true))
        func action(_ id: String, _ title: String, _ category: String, _ parameters: [EAParameterDescriptor] = [], _ output: EAValueType = .any, _ permission: String? = nil, interaction: Bool = false) {
            self.registry.register(.init(id: id, title: title, category: category, kind: .action, parameters: parameters, output: output, availability: interaction ? [.foreground, .userInteraction] : [.foreground], permissions: permission.map { Set([$0]) } ?? []))
        }
        action("anonymous.get", "Get Anonymous Mode", "Elite", [], .boolean)
        action("anonymous.set", "Set Anonymous Mode", "Elite", [bool], .boolean, "local.settings")
        action("anonymous.toggle", "Toggle Anonymous Mode", "Elite", [], .boolean, "local.settings")
        action("anonymous.scope", "Set Anonymous Mode Until Leaving Chat", "Elite", [chat, bool], .boolean, "local.settings")
        action("anonymous.release", "Restore Anonymous Mode for Chat", "Elite", [chat], .boolean, "local.settings")
        action("elite.setting.get", "Get Elite Setting", "Elite", [.init(id: "setting", title: "Setting", types: [.text], defaultValue: .text("cleanLinks"))])
        action("elite.setting.set", "Change Elite Setting", "Elite", [.init(id: "setting", title: "Setting", types: [.text], defaultValue: .text("cleanLinks")), .init(id: "value", title: "Value", types: [.boolean, .text], defaultValue: .bool(true))], .any, "local.settings")
        action("telegram.sendText", "Send Text Message", "Telegram", [chat, text], .text, "telegram.write")
        action("telegram.sendTemplate", "Send Prepared Messages", "Telegram", [chat, .init(id: "templateId", title: "Message Template", types: [.text])], .object, "telegram.write")
        let templates = self.messageTemplates
        self.registry.registerImportValidator(actionId: "telegram.sendTemplate", validator: { block in
            guard case let .literal(.text(id)) = block.parameters["templateId"] else { return "Choose a local message template before importing this action" }
            guard (try? templates.load(id: id)) != nil else { return "This message template and its media are not on this device. Choose an existing local template before enabling this automation." }
            return nil
        })
        action("telegram.reply", "Reply to Message", "Telegram", [chat, text, .init(id: "message", title: "Reply To", types: [.message], required: false)], .text, "telegram.write")
        action("elite.spam", "Spam in Agreed Test Chat", "Elite", [chat, text, .init(id: "count", title: "Messages (1–20)", types: [.number], defaultValue: .number(3)), .init(id: "interval", title: "Seconds Between Messages (1–5)", types: [.number], defaultValue: .number(1))], .text, "telegram.write")
        action("elite.editAnimation", "Run EditAnimation", "Elite", [chat, text, .init(id: "style", title: "Animation Style", types: [.number], defaultValue: .number(0)), .init(id: "interval", title: "Seconds Between Edits (1–5)", types: [.number], defaultValue: .number(1))], .text, "telegram.write")
        for id in ["telegram.sendText", "telegram.reply", "elite.spam", "elite.editAnimation"] {
            self.registry.registerParameterValidator(for: id, parameter: "text") { value in
                guard case let .text(message) = value else { return "Choose message text" }
                return EliteTextSequenceConfiguration.messageTextError(for: message)
            }
        }
        action("telegram.archive", "Set Chat Archive", "Telegram", [chat, .init(id: "archived", title: "Archived", types: [.boolean], defaultValue: .bool(true))], .boolean, "telegram.write")
        action("telegram.mute", "Mute Chat", "Telegram", [chat, .init(id: "duration", title: "Seconds (0 to Unmute)", types: [.number], defaultValue: .number(3600))], .boolean, "telegram.write")
        action("telegram.read", "Mark Chat Read", "Telegram", [chat], .boolean, "telegram.write")
        action("telegram.getChat", "Get Local Chat Information", "Telegram", [chat], .object)
        let message = EAParameterDescriptor(id: "message", title: "Message", types: [.message], required: false)
        action("telegram.getMessage", "Get Local Message Information", "Telegram", [message], .object)
        action("telegram.forward", "Forward Available Message", "Telegram", [chat, message], .text, "telegram.write")
        action("telegram.editOwn", "Edit My Message", "Telegram", [message, text], .boolean, "telegram.write")
        action("telegram.deleteOwn", "Delete My Message for Everyone", "Telegram", [message], .text, "telegram.write")
        action("telegram.react", "Set Reaction", "Telegram", [message, .init(id: "emoji", title: "Reaction (Empty to Remove)", types: [.text], defaultValue: .text("👍"))], .text, "telegram.write")
        action("telegram.pin", "Set Chat Pinned", "Telegram", [chat, .init(id: "pinned", title: "Pinned", types: [.boolean], defaultValue: .bool(true))], .boolean, "telegram.write")
        action("presentation.set", "Customize Avatar and Name", "Avatars", [chat, .init(id: "alias", title: "Display Name", types: [.text], required: false), .init(id: "firstName", title: "First Name", types: [.text], required: false), .init(id: "lastName", title: "Last Name", types: [.text], required: false), .init(id: "initials", title: "Initials", types: [.text], required: false), .init(id: "gradient", title: "Avatar Gradient", types: [.text], required: false)], .boolean, "local.presentation")
        action("presentation.reset", "Restore Original Appearance", "Avatars", [chat], .boolean, "local.presentation")
        action("presentation.get", "Get Custom Name and Initials", "Avatars", [chat], .object)
        action("presentation.copy", "Copy Avatar and Name", "Avatars", [chat, .init(id: "sourceChat", title: "Copy From", types: [.chat])], .boolean, "local.presentation")
        if var descriptor = self.registry.descriptor(id: "presentation.set") {
            descriptor.parameters.append(contentsOf: [
                .init(id: "avatarColor", title: "Avatar Color", types: [.color], required: false),
                .init(id: "colors", title: "Background Colors", types: [.list], required: false),
                .init(id: "animation", title: "Gradient Animation", types: [.text], required: false),
                .init(id: "duration", title: "Animation Duration in Seconds", types: [.number], required: false),
                .init(id: "intensity", title: "Animation Intensity (0–1)", types: [.number], required: false),
                .init(id: "clockwise", title: "Clockwise", types: [.boolean], required: false)
            ])
            self.registry.register(descriptor)
        }
        let allChats = EAParameterDescriptor(id: "allChats", title: "Apply to All Chats", types: [.boolean], defaultValue: .bool(false))
        action("presentation.ghost", "Set Ghost Avatar", "Avatars", [chat, allChats, bool], .boolean, "local.presentation")
        action("presentation.deletedName", "Show Deleted Account Name", "Avatars", [chat, allChats, bool], .boolean, "local.presentation")
        action("presentation.warningLabel", "Set Chat Label", "Avatars", [chat, allChats, .init(id: "label", title: "Label", types: [.text], defaultValue: .text("fake"))], .boolean, "local.presentation")
        action("presentation.blockSending", "Block My Outgoing Messages", "Chats", [chat, bool], .boolean, "local.settings")
        let retainedFilters = [chat, EAParameterDescriptor(id: "incoming", title: "Messages From", types: [.boolean], required: false), EAParameterDescriptor(id: "lastDay", title: "Deleted in the Last 24 Hours", types: [.boolean], defaultValue: .bool(false))]
        action("history.hideDeleted", "Hide Deleted Messages in Chat", "Messages", retainedFilters, .number, "local.presentation")
        action("history.showDeleted", "Show Deleted Messages in Chat", "Messages", retainedFilters, .number, "local.presentation")
        action("history.purgeDeleted", "Erase Local Copies of Deleted Messages", "Messages", retainedFilters, .number, "local.history.erase")
        action("text.cleanLinks", "Remove Tracking from Links", "Text", [.init(id: "text", title: "Text", types: [.text])], .text)
        action("local.clipboard", "Copy Value", "Device", [.init(id: "text", title: "Text", types: [.text])], .boolean, "local.clipboard")
        action("local.haptic", "Play Haptic Feedback", "Device", [], .boolean)
        action("local.sound", "Play Notification Sound", "Device", [], .boolean)
        action("local.alert", "Show Message", "Device", [.init(id: "text", title: "Message", types: [.text])], .boolean, nil, interaction: true)
        self.registry.register(.askForText)
        action("local.confirm", "Ask for Confirmation", "Device", [.init(id: "text", title: "Question", types: [.text])], .boolean, nil, interaction: true)
        action("ui.openChat", "Open Chat", "Interface", [chat], .boolean, "local.navigation")
        action("ui.openProfile", "Open Profile", "Interface", [chat], .boolean, "local.navigation")
        self.registerDataComponents()
        self.registerEmojiStatusComponents()
        self.registerAvatarScopeComponents()
        self.registry.registerPreview(for: "anonymous.get") { _, context in context.variables["anonymous"] ?? .null }
        self.registry.registerPreview(for: "anonymous.set") { parameters, context in
            guard let enabled = parameters["enabled"]?.bool else { throw EliteAutomationAdapterError("Choose On or Off") }
            context.variables["elite.anonymous"] = .bool(enabled)
            context.variables["anonymous"] = .bool(enabled)
            return .bool(enabled)
        }
        self.registry.registerPreview(for: "anonymous.toggle") { _, context in
            guard let current = context.variables["anonymous"]?.bool else { throw EliteAutomationAdapterError("Anonymous Mode is unavailable") }
            context.variables["anonymous"] = .bool(!current)
            context.variables["elite.anonymous"] = .bool(!current)
            return .bool(!current)
        }
        self.registry.registerPreview(for: "elite.setting.get") { parameters, context in
            guard let key = parameters["setting"]?.string, let value = context.variables["elite." + key] else { throw EliteAutomationAdapterError("Unknown Elite setting") }
            return value
        }
        self.registry.registerPreview(for: "elite.setting.set") { parameters, context in
            guard let key = parameters["setting"]?.string, let prior = context.variables["elite." + key],
                  let value = parameters["value"], prior.type == value.type else { throw EliteAutomationAdapterError("Choose a compatible setting and value") }
            if key == "activityMode", value.string.flatMap(EliteActivityMode.init(rawValue:)) == nil { throw EliteAutomationAdapterError("Choose an activity mode") }
            context.variables["elite." + key] = value
            if key == "anonymous" { context.variables["anonymous"] = value }
            return value
        }
        self.registry.registerPreview(for: "text.cleanLinks") { values, _ in .text(EliteContentTools.cleanLinks(in: values["text"]?.string ?? "")) }
        for id in ["anonymous.get", "anonymous.set", "anonymous.toggle", "anonymous.release", "elite.setting.get", "elite.setting.set", "presentation.set", "presentation.get", "presentation.reset", "text.cleanLinks"] {
            if var descriptor = self.registry.descriptor(id: id) {
                descriptor.availability = [.foreground, .backgroundWhenAllowed]
                self.registry.register(descriptor)
            }
        }
    }
}
