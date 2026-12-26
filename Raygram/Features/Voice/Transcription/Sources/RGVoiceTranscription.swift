import ChatMessageLocalTranscription
import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import TelegramPresentationData
import RGCore
import RGFeaturesShared

/// Transcription of voice messages and round videos (owner's decision 2026-10-21, no switches):
/// the account has Telegram Premium → Telegram's own server transcription; otherwise Apple Speech, for
/// voice messages and round videos alike. The choice is made at the moment of the request from the
/// account's live `isPremium`, so a Premium that appears or ends switches the engine on the fly; text
/// that is already there stays, new transcriptions go to the new engine.
public enum RGVoiceTranscription {
    /// Ray never uses Premium transcription or a server fallback.
    public static func localTranscript(path: String, locale: Locale) -> Signal<RGSpeechTranscript, RGSpeechError> {
        RGSpeechRecognition.authorize() |> mapToSignalPromotingError { allowed -> Signal<RGSpeechTranscript, RGSpeechError> in
            guard allowed else { return .fail(.notAuthorized) }
            return RGSpeechRecognition.pass(path: path, locale: locale, localOnly: true)
        }
    }

    /// The transcribe button is shown to everyone.
    public static func showsTranscribeButton() -> Bool {
        return true
    }

    /// True → Apple Speech (`transcribeWithAppleSpeech`), false → `engine.messages.transcribeAudio`.
    public static func usesAppleSpeech(context: AccountContext) -> Bool {
        return !context.isPremium
    }

    public static var wordBubblesEnabled: Bool {
        return RGVoiceSettings.wordBubbles.value
    }

    public static func transcribeOnDevice(context: AccountContext, message: Message) -> Signal<Outcome, NoError> {
        if usesAppleSpeech(context: context) {
            return transcribeWithAppleSpeech(context: context, message: message)
        }
        return LocalMessageTranscription.shared.transcribe(context: context, message: EngineMessage(message))
        |> map { outcome -> Outcome in
            switch outcome {
            case .local: return .stored
            case .failed, .cancelled: return .failed
            }
        }
    }

    public enum Outcome {
        /// Text (and words) stored in the message; the bubble redraws from the message update.
        case stored
        /// Nothing usable: an error is stored, the bubble shows upstream's «could not transcribe».
        case failed
        /// Speech recognition is not allowed: nothing is stored, the caller explains it.
        case notAuthorized
    }

    /// Apple Speech for one message: downloads the file first (never a silent refusal), recognizes,
    /// stores the text with `storeLocallyTranscribedAudio` and the exact word timings in the message's
    /// derived data. The result is written to the message, not to the bubble: whoever shows the message
    /// redraws from the update (the bubble, the auto-transcription).
    public static func transcribeWithAppleSpeech(context: AccountContext, message: Message) -> Signal<Outcome, NoError> {
        let engine = context.engine
        let messageId = message.id
        return RGVoiceTranscription.recognize(context: context, message: message)
        |> map { transcript -> RGSpeechTranscript? in
            return transcript
        }
        |> `catch` { error -> Signal<RGSpeechTranscript?, RGSpeechError> in
            switch error {
            case .notAuthorized:
                return .fail(.notAuthorized)
            default:
                return .single(nil)
            }
        }
        |> mapToSignal { transcript -> Signal<Outcome, RGSpeechError> in
            return Signal { subscriber in
                let store: Signal<Never, NoError>
                if let transcript {
                    let words = RGTranscriptionWords(textLength: (transcript.text as NSString).length, words: transcript.words)
                    store = RGTranscriptionWords.store(words, messageId: messageId, engine: engine)
                    |> then(engine.messages.storeLocallyTranscribedAudio(messageId: messageId, text: transcript.text, isFinal: true, error: nil))
                } else {
                    store = RGTranscriptionWords.store(nil, messageId: messageId, engine: engine)
                    |> then(engine.messages.storeLocallyTranscribedAudio(messageId: messageId, text: "", isFinal: true, error: .generic))
                }
                return store.start(completed: {
                    subscriber.putNext(transcript == nil ? .failed : .stored)
                    subscriber.putCompletion()
                })
            }
        }
        |> `catch` { _ -> Signal<Outcome, NoError> in
            return .single(.notAuthorized)
        }
    }

    /// Recognition only (no storing): used by the auto-transcription of own messages.
    public static func recognize(context: AccountContext, message: Message) -> Signal<RGSpeechTranscript, RGSpeechError> {
        guard let file = RGVoiceTranscription.transcribableFile(in: message) else {
            return .fail(.noSpeech)
        }
        let interfaceLanguage = context.sharedContext.currentPresentationData.with({ $0 }).strings.baseLanguageCode
        return RGSpeechRecognition.authorize()
        |> castError(RGSpeechError.self)
        |> mapToSignal { authorized -> Signal<String, RGSpeechError> in
            if !authorized {
                return .fail(.notAuthorized)
            }
            return RGVoiceTranscription.downloadedPath(context: context, message: message, file: file)
        }
        |> mapToSignal { path -> Signal<RGSpeechTranscript, RGSpeechError> in
            return RGSpeechRecognition.recognize(path: path, interfaceLanguage: interfaceLanguage)
        }
    }

    /// The voice message or round video of a message.
    public static func transcribableFile(in message: Message) -> TelegramMediaFile? {
        for media in message.media {
            if let file = media as? TelegramMediaFile, file.isVoice || file.isInstantVideo {
                return file
            }
        }
        return nil
    }

    /// The local path of the complete file, fetching it if it is not downloaded yet.
    private static func downloadedPath(context: AccountContext, message: Message, file: TelegramMediaFile) -> Signal<String, RGSpeechError> {
        let mediaBox = context.account.postbox.mediaBox
        let reference = FileMediaReference.message(message: MessageReference(message), media: file).resourceReference(file.resource)
        let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(message.id.peerId), userContentType: file.isInstantVideo ? .audioVideoMessage : .audio, reference: reference)
        return Signal { subscriber in
            let fetchDisposable = fetch.start(error: { _ in
                subscriber.putError(.failed)
            })
            let dataDisposable = (mediaBox.resourceData(file.resource)
            |> filter { $0.complete }
            |> take(1)).start(next: { data in
                subscriber.putNext(data.path)
                subscriber.putCompletion()
            })
            return ActionDisposable {
                fetchDisposable.dispose()
                dataDisposable.dispose()
            }
        }
    }
}
