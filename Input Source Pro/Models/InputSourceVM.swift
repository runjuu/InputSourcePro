import AppKit
import AXSwift
import Carbon
import Combine
import Foundation
import CombineExt

@MainActor
class InputSourceVM: ObservableObject {
    let preferencesVM: PreferencesVM

    private var cancelBag = CancelBag()

    private let inputSourceChangesSubject = PassthroughSubject<Void, Never>()

    let inputSourceChangesPublisher: AnyPublisher<InputSource, Never>

    init(preferencesVM: PreferencesVM) {
        self.preferencesVM = preferencesVM
        
        inputSourceChangesPublisher = SourceReconciliationCore.observations(
            tokens: inputSourceChangesSubject.merge(with: InputSourceSwitcher.reconciliationRequested).eraseToAnyPublisher(),
            readActual: { InputSourceSwitcher.inputSourceForReconciliation() },
            observed: { IndicatorDiagnostics.record("inputSource.observed source=\($0.persistentIdentifier)") }
        )

        watchSystemNotification()

        SourceReconciliationCore.connectHeartbeat(
            tokens: Timer.interval(seconds: 1).map { _ in () }.eraseToAnyPublisher(),
            deliver: { [weak self] in
                IndicatorDiagnostics.record("inputSource.trigger reason=poll")
                self?.inputSourceChangesSubject.send(())
            }
        )
        .store(in: cancelBag)

    }

    func select(inputSource: InputSource, app: NSRunningApplication? = nil) {
        select(inputSource: inputSource, app: app, origin: .automatic)
    }

    @discardableResult
    func select(inputSource: InputSource, app: NSRunningApplication?, origin: InputSourceSelectionOrigin) -> Bool {
        IndicatorDiagnostics.record("inputSource.select source=\(inputSource.persistentIdentifier) pid=\(app?.processIdentifier ?? 0)")
        return inputSource.select(
            cJKVFixStrategy: preferencesVM.activeCJKVFixStrategy(for: app),
            for: app,
            origin: origin
        )
    }

    func systemInputSourceChanged() {
        // Reconciliation can block while reading the new system layout.
        InputSourceSwitcher.invalidateLayout()
        IndicatorDiagnostics.record("inputSource.trigger reason=TIS-notification")
        inputSourceChangesSubject.send(())
    }

    private func watchSystemNotification() {
        DistributedNotificationCenter.default()
            .publisher(for: Notification.Name(rawValue: kTISNotifySelectedKeyboardInputSourceChanged as String))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.systemInputSourceChanged() }
            .store(in: cancelBag)
    }
}
