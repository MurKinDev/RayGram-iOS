import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import Pasteboard
import RGCore
import RGFeaturesShared

/// «История правок» of one message: the current text and every saved version with its server
/// date. A long tap copies a version. No alert with an unbounded text: a list.
func rgMakeEditVersionsController(context: AccountContext, messageId: MessageId) -> ViewController {
    weak var weakController: ViewController?
    let message = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))

    let model = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, message)
    |> map { presentationData, message -> RGADScreenModel in
        var model = RGADScreenModel(title: .text(RGAppStrings.AntiDelete.Versions.title), sections: [])
        guard let message = message?._asMessage() else {
            model.sections.append(RGADSection(id: "empty", rows: [RGADRow(id: "empty", kind: .footer(RGAppStrings.AntiDelete.Versions.gone))]))
            return model
        }
        let state = RGAntiDeleteMessageState(attributes: message.attributes)
        let current = message.rgEffectiveText
        var currentText = current.text
        if currentText.isEmpty, let token = rgAntiDeleteMediaToken(message.media) {
            currentText = rgAntiDeleteMediaTitle(token)
        }
        model.sections.append(RGADSection(id: "current", rows: [
            RGADRow(id: "current.header", kind: .header(RGAppStrings.AntiDelete.Versions.current)),
            RGADRow(id: "current", kind: .text(currentText))
        ]))
        model.tap["current"] = {
            storeMessageTextInPasteboard(current.text, entities: current.entities)
        }

        let versions = state.history?.versions ?? []
        if versions.isEmpty {
            model.sections.append(RGADSection(id: "none", rows: [RGADRow(id: "none", kind: .footer(RGAppStrings.AntiDelete.Versions.none))]))
        } else {
            var rows: [RGADRow] = []
            for (index, version) in versions.enumerated().reversed() {
                let date = stringForMediumDate(timestamp: version.date, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat)
                var text = version.text
                if let media = version.mediaDescription {
                    let mediaTitle = rgAntiDeleteMediaTitle(media)
                    text = text.isEmpty ? mediaTitle : mediaTitle + "\n" + text
                }
                rows.append(RGADRow(id: "version.\(index).header", kind: .header(date)))
                rows.append(RGADRow(id: "version.\(index)", kind: .text(text)))
                model.tap["version.\(index)"] = {
                    storeMessageTextInPasteboard(version.text, entities: version.entities)
                }
            }
            rows.append(RGADRow(id: "versions.footer", kind: .footer(RGAppStrings.AntiDelete.Versions.copyHint)))
            model.sections.append(RGADSection(id: "versions", rows: rows))
        }

        var actions: [RGADRow] = [RGADRow(id: "open", kind: .action(title: RGAppStrings.AntiDelete.History.openInChat, destructive: false))]
        model.tap["open"] = {
            if let navigationController = weakController?.navigationController as? NavigationController {
                rgOpenMessage(context: context, navigationController: navigationController, messageId: messageId, threadId: message.threadId)
            }
        }
        if !versions.isEmpty {
            actions.append(RGADRow(id: "clear", kind: .action(title: RGAppStrings.AntiDelete.History.clearVersions, destructive: true)))
            model.tap["clear"] = {
                let _ = RGAntiDeleteOperations.removeEditHistory(postbox: context.account.postbox, accountId: context.account.id, messageIds: [messageId]).start()
            }
        }
        model.sections.append(RGADSection(id: "actions", rows: actions))
        return model
    }

    let controller = rgMakeADListController(context: context, model: model)
    weakController = controller
    return controller
}
