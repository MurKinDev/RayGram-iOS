import Foundation
import SwiftUI
import UIKit
import AccountContext

@MainActor
private final class RGPluginFormHostingController: UIHostingController<RGPluginFormView> {
    weak var presenter: RGPluginFormPresenter?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.presentationController?.delegate = self.presenter
    }
}

/// Presents a generic plugin form. The plugin controls field labels, defaults and
/// what happens with returned values; the host only provides native input controls.
@MainActor
final class RGPluginFormPresenter: NSObject, UIAdaptivePresentationControllerDelegate {
    private weak var controller: UIViewController?
    private var completion: ((Result<RGJSONValue, Error>) -> Void)?
    private var submitted: RGJSONValue?
    private var finished = false

    @discardableResult
    static func present(context: AccountContext, pluginName: String, spec: RGPluginFormSpec,
                        completion: @escaping (Result<RGJSONValue, Error>) -> Void) -> RGPluginFormPresenter? {
        guard UIApplication.shared.applicationState == .active,
              var root = context.sharedContext.mainWindow?.viewController?.view.window?.rootViewController else { return nil }
        while let presented = root.presentedViewController, !presented.isBeingDismissed {
            guard !(presented is RGPluginFormHostingController), !(presented is UIAlertController) else { return nil }
            root = presented
        }
        guard root.viewIfLoaded?.window != nil else { return nil }
        let presenter = RGPluginFormPresenter()
        presenter.completion = completion
        let accent = context.sharedContext.currentPresentationData.with { $0.theme.list.itemAccentColor }
        let view = RGPluginFormView(pluginName: pluginName, spec: spec, accent: Color(uiColor: accent), onSubmit: { result in
            presenter.submitted = result
            presenter.close()
        }, onClose: {
            presenter.close()
        })
        let controller = RGPluginFormHostingController(rootView: view)
        controller.presenter = presenter
        presenter.controller = controller
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        root.present(controller, animated: true)
        return presenter
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        self.finish()
    }

    func close() {
        guard let controller = self.controller, controller.presentingViewController != nil else {
            self.finish()
            return
        }
        controller.dismiss(animated: true) { [weak self] in
            self?.finish()
        }
    }

    func finish() {
        guard !self.finished else { return }
        self.finished = true
        let result = self.submitted ?? .null
        let completion = self.completion
        self.completion = nil
        completion?(.success(result))
    }
}

private struct RGPluginFormView: View {
    let pluginName: String
    let spec: RGPluginFormSpec
    let accent: Color
    let onSubmit: (RGJSONValue) -> Void
    let onClose: () -> Void

    @State private var values: [String: String]
    @State private var toggles: [String: Bool]
    @State private var selections: [String: Int]
    @State private var errorText: String?

    init(pluginName: String, spec: RGPluginFormSpec, accent: Color,
         onSubmit: @escaping (RGJSONValue) -> Void, onClose: @escaping () -> Void) {
        self.pluginName = pluginName
        self.spec = spec
        self.accent = accent
        self.onSubmit = onSubmit
        self.onClose = onClose
        var values: [String: String] = [:]
        var toggles: [String: Bool] = [:]
        var selections: [String: Int] = [:]
        for field in spec.fields {
            switch field.kind {
            case .text, .secure, .multiline:
                values[field.key] = field.defaultValue.stringValue ?? ""
            case .toggle:
                toggles[field.key] = field.defaultValue.boolValue ?? false
            case let .select(items):
                let index = field.defaultValue.intValue ?? 0
                selections[field.key] = min(max(index, 0), items.count - 1)
            }
        }
        _values = State(initialValue: values)
        _toggles = State(initialValue: toggles)
        _selections = State(initialValue: selections)
    }

    var body: some View {
        Group {
            if #available(iOS 16.0, *) {
                NavigationStack {
                    self.formContent
                }
            } else {
                NavigationView {
                    self.formContent
                }
                .navigationViewStyle(.stack)
            }
        }
        .tint(self.accent)
    }

    private var formContent: some View {
        Form {
            if !self.spec.message.isEmpty {
                Section {
                    Text(self.spec.message)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
            }
            ForEach(self.spec.fields.indices, id: \.self) { index in
                self.section(for: self.spec.fields[index])
            }
            if let errorText = self.errorText {
                Section {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section {
                self.submitButton
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 4, trailing: 0))
            }
            Section {
                Text(RGPluginStrings.formFromPlugin(self.pluginName))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle(self.spec.title.isEmpty ? RGPluginStrings.formTitle : self.spec.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(self.spec.cancelText.isEmpty ? RGPluginStrings.formCancel : self.spec.cancelText) {
                    self.onClose()
                }
            }
        }
    }

    @ViewBuilder
    private func section(for field: RGPluginFormFieldSpec) -> some View {
        switch field.kind {
        case .text, .secure, .multiline:
            Section {
                self.control(for: field)
            } header: {
                Text(field.label)
            }
        case .toggle, .select:
            Section {
                self.control(for: field)
            }
        }
    }

    @ViewBuilder
    private func control(for field: RGPluginFormFieldSpec) -> some View {
        let placeholder = field.placeholder.isEmpty ? field.label : field.placeholder
        switch field.kind {
        case .text:
            TextField(placeholder, text: self.stringBinding(field))
        case .secure:
            SecureField(placeholder, text: self.stringBinding(field))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .privacySensitive()
        case .multiline:
            ZStack(alignment: .topLeading) {
                if (self.values[field.key] ?? "").isEmpty {
                    Text(placeholder)
                        .foregroundColor(.secondary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: self.stringBinding(field))
                    .frame(minHeight: 120)
            }
        case .toggle:
            Toggle(field.label, isOn: Binding(get: {
                self.toggles[field.key] ?? false
            }, set: { value in
                self.toggles[field.key] = value
                self.errorText = nil
            }))
            .tint(self.accent)
        case let .select(items):
            Picker(field.label, selection: Binding(get: {
                self.selections[field.key] ?? 0
            }, set: { value in
                self.selections[field.key] = value
                self.errorText = nil
            })) {
                ForEach(items.indices, id: \.self) { index in
                    Text(items[index]).tag(index)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private func stringBinding(_ field: RGPluginFormFieldSpec) -> Binding<String> {
        Binding(get: {
            self.values[field.key] ?? ""
        }, set: { value in
            self.values[field.key] = value
            self.errorText = nil
        })
    }

    @ViewBuilder
    private var submitButton: some View {
        let button = Button {
            self.submit()
        } label: {
            Text(self.spec.confirmText.isEmpty ? RGPluginStrings.formSubmit : self.spec.confirmText)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 30)
        }
        if #available(iOS 26.0, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }

    private func submit() {
        var result: [String: RGJSONValue] = [:]
        for field in self.spec.fields {
            switch field.kind {
            case .text, .secure, .multiline:
                let value = self.values[field.key] ?? ""
                if field.required && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.errorText = RGPluginStrings.formInvalid
                    return
                }
                if value.utf16.count > field.maxLength {
                    self.errorText = RGPluginStrings.formInvalid
                    return
                }
                result[field.key] = .string(value)
            case .toggle:
                result[field.key] = .bool(self.toggles[field.key] ?? false)
            case let .select(items):
                let index = self.selections[field.key] ?? 0
                guard items.indices.contains(index) else {
                    self.errorText = RGPluginStrings.formInvalid
                    return
                }
                result[field.key] = .string(items[index])
            }
        }
        self.errorText = nil
        self.onSubmit(.object(result))
    }
}
