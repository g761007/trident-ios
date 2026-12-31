//
//  AppState+Registration.swift
//  Trident
//
//  Copying device IDs and registering devices with Apple. Only when the user asks: IDs go to the
//  clipboard or the file they choose, never to the log, and the browser opens Apple's page.
//

import AppKit
import UniformTypeIdentifiers

extension AppState {
    private func isSimulator(_ id: String) -> Bool { devices.first { $0.id == id }?.isSimulator ?? false }

    /// The device as Apple takes it; nil for a simulator and an ID that is not a hardware UDID.
    func registrable(_ id: String) -> RegistrableDevice? {
        RegistrableDevice(id: id, name: deviceName(id), isSimulator: isSimulator(id))
    }

    /// The devices of a menu opened on this device's row (see `DeviceRegistration.scope`).
    func registrableDevices(clicked id: String) -> [RegistrableDevice] {
        DeviceRegistration.scope(clicked: id, checked: tableRows.filter(\.isChecked).map(\.id)).compactMap(registrable)
    }

    /// The ID to copy: a hardware UDID, or a running simulator's. An ID stored for a device that is
    /// not connected must be a hardware UDID: a UUID could be of another kind.
    func copyableID(_ id: String) -> String? { isSimulator(id) ? id : registrable(id)?.id }

    func copyToPasteboard(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: A device missing from the profile

    func canRegister(_ id: String) -> Bool {
        Preflight.isMissingFromProfile(deviceID: id, profile: appProfile) && newProfileName(including: id) == nil && registrable(id) != nil
    }

    /// The checked devices, and the one whose tag was clicked, that have to be registered for the
    /// chosen build. Not the others on the page: each device registered uses up a place of the account.
    func devicesMissingFromProfile(clicked id: String) -> [RegistrableDevice] {
        tableRows.filter { $0.isChecked || $0.id == id }.map(\.id).filter(canRegister).compactMap(registrable)
    }

    /// "Register This Device…": the ID is on the clipboard before Apple's page opens. The popover
    /// closes when the browser comes to the front, so the status line says it too.
    func registerDevice(_ id: String) {
        guard let device = registrable(id) else { return }
        copyToPasteboard(device.id)
        showTransient(StatusItem(level: .info, isWarning: false, text: UIText.registerCopied), seconds: 10)
        announce(UIText.registerCopied)
        openURL(DeviceRegistration.pageURL)
    }

    // MARK: Apple's devices file

    func exportForApple(_ devices: [RegistrableDevice]) {
        guard !devices.isEmpty, let url = chooseExportURL() else { return }
        do {
            try Data(DeviceRegistration.appleFile(devices).utf8).write(to: url, options: .atomic)
        } catch {
            let text = UIText.exportFailed(error.localizedDescription)
            showTransient(StatusItem(level: .blocking, isWarning: true, text: text), seconds: 10)
            announce(text)
        }
    }

    static func askForExportURL() -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = DeviceRegistration.fileName
        return panel.runModal() == .OK ? panel.url : nil
    }
}
