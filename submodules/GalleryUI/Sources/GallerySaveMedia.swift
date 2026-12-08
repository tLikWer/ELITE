import AccountContext
import Display
import PresentationDataUtils
import SaveProgressScreen
import SaveToCameraRoll
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData

func saveGalleryMedia(context: AccountContext, peerId: EnginePeer.Id, reference: AnyMediaReference, controller: ViewController) {
    let strings = context.sharedContext.currentPresentationData.with { $0.strings }
    let progress = SaveProgressScreen(context: context, content: .progress(strings.Story_TooltipSaving, 0))
    controller.present(progress, in: .current)
    let disposable = (SaveToCameraRoll.saveToCameraRollChecked(context: context, userLocation: .peer(peerId), mediaReference: reference)
    |> deliverOnMainQueue).start(next: { [weak progress] value in
        progress?.content = .progress(strings.Story_TooltipSaving, value)
    }, error: { [weak controller, weak progress] error in
        progress?.dismiss()
        if case .permissionDenied = error { return }
        let text = strings.baseLanguageCode.lowercased().hasPrefix("ru") ? "Не удалось сохранить файл в Фото." : "Couldn’t save this file to Photos."
        controller?.present(textAlertController(context: context, title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), in: .window(.root))
    }, completed: { [weak progress] in
        progress?.content = .completion(strings.Story_TooltipSaved)
        Queue.mainQueue().after(3.0) { [weak progress] in progress?.dismiss() }
    })
    progress.cancelled = { disposable.dispose() }
}
