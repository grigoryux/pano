import Foundation
import Testing
@testable import MonitorFeatures

// «Что изменится» заранее говорит, как «Применить сейчас» запишет раскладку: постоянная запись меняет настройки macOS, и владелец
// должен узнать об этом до нажатия, а не из журнала после (лестница приёмки, ступень L3).

@Suite("«Что изменится»: запишется насовсем или только на сеанс")
struct PersistenceLineTests {
    @Test("Постоянная запись названа «насовсем»; запись на сеанс — с причиной (набор неполный или экраны опознаны неоднозначно)")
    func lines() {
        let permanent = PreviewPresenter.persistenceLine(.permanent)
        #expect(permanent.text.contains("«Применить сейчас» запишет раскладку насовсем"), "\(permanent.text)")
        #expect(permanent.symbol == "internaldrive" && permanent.tone == .neutral)

        let session = PreviewPresenter.persistenceLine(.session)
        #expect(session.text.contains("только до выхода из системы") && session.text.contains("лишний"), "\(session.text)")
        #expect(session.symbol == "clock" && session.tone == .neutral)
    }

    @Test("Разница без сведений о способе записи способа не обещает; заготовка «поменялись местами» — запись насовсем")
    func unknownByDefault() {
        #expect(LayoutDiff(changes: []).persistence == nil)
        #expect(MonitorFixtures.swappedDiff.persistence == .permanent)
        #expect(LayoutDiff(changes: [], persistence: .session).persistence == .session)
    }
}
