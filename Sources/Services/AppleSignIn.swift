import AuthenticationServices
import CryptoKit
import UIKit

/// Системный лист «Вход с Apple». Ни имени, ни почты не просим: приложению нужно только узнать человека в следующий раз
@MainActor
final class AppleSignIn: NSObject {
    enum Outcome {
        case done(AppleProof)
        case cancelled
        /// Что сказать человеку
        case failed(String)
    }

    private let nonce = UUID().uuidString + UUID().uuidString
    private var controller: ASAuthorizationController?
    private var finish: CheckedContinuation<Outcome, Never>?

    static func ask() async -> Outcome {
        await AppleSignIn().run()
    }

    private func run() async -> Outcome {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        // Лист живёт, пока его держим мы
        self.controller = controller
        return await withCheckedContinuation { continuation in
            finish = continuation
            controller.performRequests()
        }
    }

    private func end(_ outcome: Outcome) {
        finish?.resume(returning: outcome)
        finish = nil
        controller = nil
    }
}

extension AppleSignIn: ASAuthorizationControllerDelegate {
    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        MainActor.assumeIsolated {
            let credential = authorization.credential as? ASAuthorizationAppleIDCredential
            guard let token = credential?.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
                return end(.failed("Apple не прислала ответ. Попробуйте ещё раз"))
            }
            end(.done(AppleProof(token: token, nonce: nonce)))
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        MainActor.assumeIsolated {
            if (error as? ASAuthorizationError)?.code == .canceled { return end(.cancelled) }
            print("AppleSignIn: \(error)")
            end(.failed("Не получилось войти через Apple. Проверьте интернет и что iPhone вошёл в аккаунт Apple: Настройки, самая верхняя строка"))
        }
    }
}

extension AppleSignIn: ASAuthorizationControllerPresentationContextProviding {
    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow ?? ASPresentationAnchor()
        }
    }
}
