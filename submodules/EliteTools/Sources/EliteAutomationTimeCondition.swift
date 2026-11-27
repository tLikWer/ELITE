import Foundation
import UIKit
import AsyncDisplayKit
import Display
import AccountContext
import TelegramPresentationData
import ItemListUI
import EliteAutomation

func eaEditorClockTitle(_ minutes: Int) -> String {
    let date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(minutes) * 60)
    // Use components rather than elapsed seconds across a daylight-saving transition.
    let components = DateComponents(hour: minutes / 60, minute: minutes % 60)
    let clock = Calendar.current.date(from: components) ?? date
    return DateFormatter.localizedString(from: clock, dateStyle: .none, timeStyle: .short)
}

final class EliteAutomationTimeRangeController: EliteListController {
    private var start: Int
    private var end: Int
    private let updated: (EACondition) -> Void
    init(context: AccountContext, condition: EACondition? = nil, updated: @escaping (EACondition) -> Void) {
        let range = condition.flatMap(eaEditorTimeRange)
        self.start = range?.start ?? 360; self.end = range?.end ?? 720; self.updated = updated
        super.init(context: context, title: eliteText(context, "Время суток", "Time of Day"))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func navigationAction() -> ItemListNavigationButton? {
        ItemListNavigationButton(content: .text(self.l("Готово", "Done")), style: .bold, enabled: true, action: { [weak self] in
            guard let self else { return }; self.updated(eaEditorTimeCondition(start: self.start, end: self.end)); self.dismiss()
        })
    }
    override func sections() -> [[EliteRow]] {
        [[.action(self.l("С", "From"), eaEditorClockTitle(self.start), { [weak self] in self?.edit(start: true) }),
          .action(self.l("До", "Until"), eaEditorClockTitle(self.end), { [weak self] in self?.edit(start: false) })],
         [.info(self.l("Местное время устройства. Начало включается, конец — нет. Диапазон может переходить через полночь; одинаковое время означает весь день.", "Uses the device’s local time. Includes the start and excludes the end. A range can cross midnight; equal times mean all day."))]]
    }
    private func edit(start: Bool) {
        self.push(EliteAutomationClockController(context: self.context, minutes: start ? self.start : self.end) { [weak self] minutes in
            guard let self else { return }
            if start { self.start = minutes } else { self.end = minutes }
            self.reloadEntries()
        })
    }
}

private final class EliteAutomationClockController: ViewController {
    private let context: AccountContext
    private let picker = UIDatePicker()
    private let minutes: Int
    private let updated: (Int) -> Void
    init(context: AccountContext, minutes: Int, updated: @escaping (Int) -> Void) {
        self.context = context; self.minutes = minutes; self.updated = updated
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: context.sharedContext.currentPresentationData.with { $0 }))
        self.title = eliteText(context, "Время", "Time")
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: eliteText(context, "Готово", "Done"), style: .done, target: self, action: #selector(done))
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode(); self.displayNodeDidLoad()
        let data = self.context.sharedContext.currentPresentationData.with { $0 }
        self.displayNode.backgroundColor = data.theme.list.blocksBackgroundColor
        self.picker.datePickerMode = .time; self.picker.preferredDatePickerStyle = .wheels
        self.picker.overrideUserInterfaceStyle = data.theme.overallDarkAppearance ? .dark : .light
        self.picker.date = Calendar.current.date(from: DateComponents(hour: self.minutes / 60, minute: self.minutes % 60)) ?? Date()
        self.view.addSubview(self.picker)
    }
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.picker.frame = CGRect(x: 0, y: self.navigationLayout(layout: layout).navigationFrame.maxY + 20, width: layout.size.width, height: 250)
    }
    @objc private func done() {
        let values = Calendar.current.dateComponents([.hour, .minute], from: self.picker.date)
        self.updated((values.hour ?? 0) * 60 + (values.minute ?? 0)); self.dismiss()
    }
}
