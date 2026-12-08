import AccountContext
import Display
import TelegramCore
import TelegramPresentationData

public func eliteActivityModeTitle(_ mode: EliteActivityMode, isRussian: Bool) -> String {
    switch mode {
    case .normal: return isRussian ? "Обычная" : "Normal"
    case .hidden: return isRussian ? "Скрывать активность" : "Hide activity"
    case .typing: return isRussian ? "Печатает" : "Typing"
    case .recordingVoice: return isRussian ? "Записывает голосовое" : "Recording voice"
    case .uploadingPhoto: return isRussian ? "Отправляет фото" : "Sending photo"
    case .uploadingVideo: return isRussian ? "Отправляет видео" : "Sending video"
    case .uploadingFile: return isRussian ? "Отправляет файл" : "Sending file"
    case .playingGame: return isRussian ? "Играет" : "Playing game"
    case .recordingVideoMessage: return isRussian ? "Записывает видеосообщение" : "Recording video message"
    case .uploadingVideoMessage: return isRussian ? "Отправляет видеосообщение" : "Sending video message"
    case .choosingSticker: return isRussian ? "Выбирает стикер" : "Choosing sticker"
    }
}

public func eliteActivitySettingsSheet(context: AccountContext, updated: @escaping () -> Void = {}) -> ActionSheetController {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let isRussian = presentationData.strings.baseLanguageCode.lowercased().hasPrefix("ru")
    let settings = context.account.network.eliteSettings
    let sheet = ActionSheetController(presentationData: presentationData)
    let choices: [ActionSheetItem] = EliteActivityMode.allCases.map { mode in
        let title = (settings.activityMode == mode ? "✓ " : "") + eliteActivityModeTitle(mode, isRussian: isRussian)
        return ActionSheetButtonItem(title: title, action: { [weak sheet] in
            settings.activityMode = mode
            sheet?.dismissAnimated()
            updated()
        })
    }
    sheet.setItemGroups([
        ActionSheetItemGroup(items: choices),
        ActionSheetItemGroup(items: [ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, action: { [weak sheet] in sheet?.dismissAnimated() })])
    ])
    return sheet
}
