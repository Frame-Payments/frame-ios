//
//  OnboardingContainerViewModel.swift
//  Frame-iOS
//
//  Created by Frame Payments on 1/6/26.
//

import Foundation
import SwiftUI
import Frame
import EvervaultInputs
import CoreLocation
import LinkKit

enum OnboardingField: Hashable {
    case authPhone, authBirthMonth, authBirthDay, authBirthYear

    /// Which screen / surface this field belongs to. Drives error-dictionary partitioning so
    /// validating one screen doesn't clobber errors on another.
    var group: OnboardingFieldGroup {
        switch self {
        case .authPhone, .authBirthMonth, .authBirthDay, .authBirthYear:
            return .phoneAuth
        }
    }
}

enum OnboardingFieldGroup {
    case phoneAuth
}

enum BusinessRole: String, CaseIterable, Identifiable {
    case owner
    case controller

    var id: String { rawValue }

    var label: String {
        switch self {
        case .owner: return "Owner (I own 25% or more of this business)"
        case .controller: return "Controller"
        }
    }
}

enum BusinessStructure: String, CaseIterable, Identifiable {
    case soleProprietorship = "sole_proprietorship"
    case singleMemberLLC = "single_member_llc"
    case multiMemberLLC = "multi_member_llc"
    case privateCorporation = "private_corporation"
    case publicCorporation = "public_corporation"
    case privatePartnership = "private_partnership"
    case nonProfit = "non_profit"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .soleProprietorship: return "Sole Proprietorship"
        case .singleMemberLLC: return "Single Member LLC"
        case .multiMemberLLC: return "Multi-member LLC"
        case .privateCorporation: return "Private Corporation"
        case .publicCorporation: return "Public Corporation"
        case .privatePartnership: return "Private Partnership"
        case .nonProfit: return "Non Profit"
        }
    }
}

@MainActor
class OnboardingContainerViewModel: ObservableObject {
    @Published var onboardingFlow: [OnboardingFlow] = []
    @Published var progressiveSteps: [OnboardingFlow] = []
    @Published var currentStep: OnboardingFlow = .personalInformation
    @Published var requiredCapabilities: [FrameObjects.Capabilities]

    /// The set the flow launched with. ``requiredCapabilities`` is drained as capabilities are
    /// satisfied, so it cannot answer what the flow set out to do.
    let originallyRequiredCapabilities: [FrameObjects.Capabilities]

    /// The flow the host asked to present. Steps follow this, not the account fetched later.
    let accountType: FrameObjects.AccountType

    /// Set when the loaded account's type is not ``accountType``. The container stops on it.
    @Published var accountTypeMismatch: String?

    /// `true` once an existing account has been read, or immediately when there is no account to read.
    @Published var didCheckAccountType: Bool

    /// Role of the person filling out business personal info.
    @Published var businessRole: BusinessRole?

    /// Shown under the role picker when Continue is tapped with no role.
    @Published var businessRoleError: String?

    @Published var beneficialOwners: [BeneficialOwners.Owner] = []

    /// Owner written from personal info. A later submit updates this record even if the email changed.
    private var submittedBusinessOwnerId: String?

    @Published var cardData = PaymentCardData()
    @Published var bankAccount = FrameObjects.BankAccount(accountType: .checking)
    @Published var paymentMethodVerification: ThreeDSecureVerification?
    @Published var selectedPaymentMethod: FrameObjects.PaymentMethod?
    @Published var selectedPayoutMethod: FrameObjects.PaymentMethod?
    @Published var createdBillingAddress = FrameObjects.BillingAddress(country: AvailableCountry.defaultCountry.alpha2Code, postalCode: "")
    @Published var paymentMethods: [FrameObjects.PaymentMethod] = []
    @Published var payoutMethods: [FrameObjects.PaymentMethod] = []
    /// ID of the payment method currently elected as the account's payout destination, so the
    /// payout list can mark which row is primary.
    @Published var primaryPayoutMethodId: String?
    @Published var ipAddress: String?
    @Published var userCoordinates: CLLocationCoordinate2D?
    @Published var termsOfServiceToken: String?

    @Published var fieldErrors: [OnboardingField: String] = [:]
    @Published var phoneCountry: PhoneCountrySelection = .default
    @Published var authPhoneNumber: String = ""
    @Published var authBirthMonth: String = ""
    @Published var authBirthDay: String = ""
    @Published var authBirthYear: String = ""

    @Published var proveUserInfo: ProveUserInfo?
    @Published var showProveOTPEntry: Bool = false
    @Published var pendingTwilioVerificationId: String?
    @Published var pendingTwilioVerificationAccountId: String?
    @Published var isPerformingAction: Bool = false

    /// Set when Prove fails after its OTP sheet was used and the Twilio fallback takes over. The
    /// sheet is (re)presented as `.phone`, so the applicant keeps a code-entry screen in front of
    /// them instead of being dropped back to the phone form.
    @Published var proveSheetFellBackToTwilio: Bool = false

    /// Set once the applicant has been asked for a Prove OTP on this attempt. `showProveOTPEntry`
    /// cannot answer that at failure time: `submitProveOTP` lowers it to dismiss the sheet before
    /// Prove has judged the code, so by the time the rejection arrives the sheet is already gone.
    private var proveOTPWasRequested: Bool = false

    /// Set when the applicant dismisses the Prove OTP sheet. The Prove SDK reports that
    /// cancellation as an ordinary auth error, so this distinguishes "user backed out" from
    /// "Prove failed" and keeps `sendOTPVerification` from toasting on a deliberate dismiss.
    private var proveOTPCancelledByUser: Bool = false

    /// Set to `true` once the applicant has verified identity with a government ID via Persona
    /// (the no-SSN path). While `true`, the SSN input and the "I don't have a social security
    /// number" button are hidden, SSN validation is skipped, and no SSN is sent to the API.
    @Published var identityVerifiedViaGovId: Bool = false
    /// Set to `true` when a capability lists `individual.identity_document` as due — a step-up on an
    /// account that carries no `idv` capability.
    @Published var identityDocumentRequired: Bool = false
    /// Set to `true` when a capability lists `individual.kyc` as due — details were rejected while
    /// complete (FRA-6552), so the applicant must be able to correct them.
    @Published var correctedKycDetailsRequired: Bool = false
    /// The Persona inquiry id used for the successful government-ID verification, if any.
    @Published var personaInquiryId: String?

    /// How onboarding ended. `nil` until ``resolveFinalOutcome()`` has run.
    @Published var finalOutcome: OnboardingOutcome?

    /// Whether the flow ends on the confirmation screen, so every rebuild agrees with the first.
    var showCompletionScreen: Bool = true

    /// Whether the SSN input is hidden. A demand for corrected details outranks both signals — the
    /// applicant cannot fix rejected details through a field they cannot see.
    var skipsSSNEntry: Bool {
        !correctedKycDetailsRequired && (identityVerifiedViaGovId || identityDocumentRequired)
    }

    /// Either signal alone requires Persona: the merchant asked for `idv`, or the backend stepped
    /// this account up via `currently_due`.
    var governmentIdRequired: Bool {
        requiredCapabilities.contains(.idv) || identityDocumentRequired
    }

    private var plaidHandler: Handler?
    private var personaService: PersonaService?

    private var proveOTPContinuation: CheckedContinuation<String?, Never>?

    @Published var createdCustomerIdentity = CustomerIdentityRequest.CreateCustomerIdentityRequest(firstName: "", lastName: "", dateOfBirth: "", email: "", phoneNumber: "",
                                                                                                   ssn: "", address: FrameObjects.BillingAddress(postalCode: ""))

    var accountId: String?
    var existingAccountHasTOS: Bool = false
    let formatter = ISO8601DateFormatter()

    /// True when this flow began the active onboarding session — either from a host-supplied client
    /// secret or a self-minted one — and is therefore responsible for ending it on completion/dismiss.
    private(set) var ownsOnboardingSession = false

    /// Session token (`onb_sess_…` or `pyt_sess_…`) for account-scoped reads. The payment-method
    /// list does not accept a publishable key.
    private var onboardingClientSecret: String?

    /// Set once this flow has torn its session down, so a mint already in flight doesn't install a
    /// token afterwards — one that lands post-teardown has nothing left to end it.
    private var hasEndedOnboardingSession = false

    init(accountId: String?,
         requiredCapabilities: [FrameObjects.Capabilities],
         accountType: FrameObjects.AccountType = .individual) {
        self.accountId = accountId
        self.requiredCapabilities = requiredCapabilities
        self.originallyRequiredCapabilities = requiredCapabilities
        self.accountType = accountType
        let missingAccount = accountId?.isEmpty != false
        self.didCheckAccountType = missingAccount
        if accountType == .business, missingAccount {
            self.accountTypeMismatch = "Business onboarding needs an existing business account."
        }
        FrameNetworking.shared.setAccountIdIfUnset(accountId)
    }
    
    /// How a step ended — a step that cannot be completed is distinct from one that merely failed.
    enum StepResult: Equatable {
        /// The step is done; move to the next one.
        case advance

        /// Did not complete, but retrying here is still worthwhile. The failing path already toasted.
        case stay

        /// No road forward remains: end onboarding on the terminal screen showing this outcome.
        case blocked(OnboardingOutcome)
    }

    /// Re-reads the account and resolves how onboarding actually ended. Capability status settles
    /// asynchronously, so this re-fetches rather than trusting state read earlier in the flow.
    ///
    /// - Returns: The resolved outcome; ``OnboardingOutcome/pendingReview`` when the fetch fails,
    ///   since without an answer the flow must not claim success.
    @discardableResult
    func resolveFinalOutcome() async -> OnboardingOutcome {
        guard let accountId else { return .pendingReview }

        do {
            let (account, error) = try await AccountsAPI.getAccountWith(accountId: accountId)
            if let error {
                reportError(error)
                return .pendingReview
            }
            guard let capabilities = account?.capabilities else { return .pendingReview }

            let outcome = OnboardingOutcome.resolve(from: capabilities,
                                                    required: originallyRequiredCapabilities)
            self.finalOutcome = outcome
            return outcome
        } catch let error {
            print(error)
            return .pendingReview
        }
    }

    // Load existing account object to show on account page.
    func checkExistingAccount(updateCapabilies: Bool = false) async {
        guard let accountId, !accountId.isEmpty else {
            didCheckAccountType = true
            return
        }
        defer { didCheckAccountType = true }
        do {
            let (account, error) = try await AccountsAPI.getAccountWith(accountId: accountId)
            reportError(error)

            if let account, account.accountType != accountType {
                accountTypeMismatch = "This onboarding is for \(Self.accountTypeArticle(accountType)) account. The account on this session is \(Self.accountTypeArticle(account.accountType)) account."
                return
            }

            // Capabilities and terms are not profile. `profile` on this GET is ignored: a
            // one-time prefill arrives on the phone-verification confirm instead.
            if account?.capabilities?.contains(where: { $0.name == FrameObjects.Capabilities.idv.rawValue
                                                        && $0.status == "active" }) == true {
                self.identityVerifiedViaGovId = true
            }

            if let capabilities = account?.capabilities {
                self.identityDocumentRequired = Self.requiresIdentityDocument(capabilities)
                self.correctedKycDetailsRequired = Self.requiresCorrectedKycDetails(capabilities)
            }

            self.existingAccountHasTOS = account?.termsOfService?.acceptedAt != nil
            if let account {
                self.primaryPayoutMethodId = account.payoutPaymentMethodId
            }

            guard updateCapabilies else { return }
            if let capabilities = account?.capabilities {
                let accountCapabilities = capabilities.compactMap({ FrameObjects.Capabilities(rawValue: $0.name) })
                if Set(accountCapabilities).isSuperset(of: Set(requiredCapabilities)) {
                    // Check what needs to be completed
                    self.updateCapabilitiesBasedOnCompletion(accountCapabilities: capabilities)
                } else {
                    // Update capabilities to match what is required by merchant
                    let request = CapabilityRequest.RequestCapabilitiesRequest(capabilities: requiredCapabilities)
                    let (_, _) = try await CapabilitiesAPI.requestCapabilities(accountId: accountId, request: request)
                    // Then recheck account.
                    await self.checkExistingAccount()
                }
            }
        } catch let error {
            print(error)
        }
    }
    
    /// Scans every capability, not just `kyc` — a payout-only account gets the same key on
    /// `bank_account_receive`. Reads actionable keys only, so a dead capability cannot demand a document.
    static func requiresIdentityDocument(_ capabilities: [FrameObjects.Capability]) -> Bool {
        capabilities.contains { capability in
            capability.actionableRequirements.contains(FrameObjects.CapabilityRequirementKey.identityDocument)
        }
    }

    /// Whether a KYC run was rejected on complete-but-wrong details, surfaced as `individual.kyc` (FRA-6552).
    static func requiresCorrectedKycDetails(_ capabilities: [FrameObjects.Capability]) -> Bool {
        capabilities.contains { capability in
            capability.actionableRequirements.contains(FrameObjects.CapabilityRequirementKey.kyc)
        }
    }

    func updateCapabilitiesBasedOnCompletion(accountCapabilities: [FrameObjects.Capability]) {
        self.identityDocumentRequired = Self.requiresIdentityDocument(accountCapabilities)
        self.correctedKycDetailsRequired = Self.requiresCorrectedKycDetails(accountCapabilities)

        // Check to see which capabilites are completed, skip any that are not needed.
        accountCapabilities.forEach { capability in
            let requiredCapability = FrameObjects.Capabilities(rawValue: capability.name)
            guard capability.currentlyDue?.isEmpty == true else { return }
            // idv's requirement is event-driven and declares no field keys, so its currently_due is
            // empty even before verification happens. Status is the only signal that it's satisfied.
            if requiredCapability == .idv, capability.status != "active" { return }
            self.requiredCapabilities.removeAll(where: { $0 == requiredCapability })
        }
        self.updateOnboardingFlow()
    }
    
    func updateOnboardingFlow() {
        let onboardingArray = OnboardingFlow.steps(accountType: accountType,
                                                   capabilities: requiredCapabilities,
                                                   showCompletionScreen: showCompletionScreen)
        self.onboardingFlow = onboardingArray
        self.currentStep = onboardingArray.first ?? .personalInformation
    }
    
    /// Binds every onboarding request to a host-supplied session token and records that this flow
    /// owns the session, so it's ended when the flow completes or is dismissed. The host mints
    /// that token with a secret key. A publishable key cannot create one.
    func beginOnboardingSession(clientSecret: String) {
        onboardingClientSecret = clientSecret
        FrameNetworking.shared.beginOnboardingSession(clientSecret: clientSecret)
        ownsOnboardingSession = true
    }

    /// Ends the onboarding session only when this flow began it, so later SDK calls revert to
    /// `pk_`/`sk_` authentication. Guarding on ownership keeps a container that never started a
    /// session from wiping one another flow may own.
    func endOnboardingSessionIfOwned() {
        // Latched before the ownership guard: an in-flight mint must be refused even when this flow
        // doesn't own a session yet, which is the case that leaked.
        hasEndedOnboardingSession = true
        guard ownsOnboardingSession else { return }
        FrameNetworking.shared.endOnboardingSession()
        ownsOnboardingSession = false
        onboardingClientSecret = nil
    }

    // Create new individual account if no ID was previously provided to start onboarding.
    /// - Returns: The created account, or `nil` when the request failed.
    func createIndividualAccount() async -> FrameObjects.Account? {
        guard beginAction() else { return nil }
        defer { endAction() }
        do {
            let individualAccount = AccountRequest.CreateIndividualAccount(name: FrameObjects.AccountNameInfo(firstName: createdCustomerIdentity.firstName,
                                                                                                              lastName: createdCustomerIdentity.lastName),
                                                                           email: createdCustomerIdentity.email,
                                                                           phone: FrameObjects.AccountPhoneNumber(number: createdCustomerIdentity.phoneNumber,
                                                                                                                  countryCode: phoneCountry.dialCode),
                                                                           address: createdCustomerIdentity.address,
                                                                           birthdate: createdCustomerIdentity.dateOfBirth,
                                                                           ssn: skipsSSNEntry ? nil : createdCustomerIdentity.ssn)
            let termsOfService = FrameObjects.AccountTermsOfService(token: termsOfServiceToken, ipAddress: SiftManager.getIPAddress(), acceptedAt: formatter.string(from: Date()))
            let profile = AccountRequest.CreateAccountProfile(business: nil, individual: individualAccount)
            let request = AccountRequest.CreateAccountRequest(accountType: .individual, termsOfService: termsOfService, profile: profile, capabilities: requiredCapabilities)
            let (account, error) = try await AccountsAPI.createAccount(request: request)
            if let error {
                AccountEventEmitter.emit(name: .profileUpdateFailed, screen: .personalInformation, detail: "\(error)")
            } else {
                AccountEventEmitter.emit(name: .profileUpdated, screen: .personalInformation)
            }
            reportError(error)

            guard let account else { return nil }
            self.accountId = account.id
            FrameNetworking.shared.setAccountIdIfUnset(account.id)
            return account
        } catch let error {
            print(error)
        }
        return nil
    }

    func createEmptyIndividualAccount(phoneNumber: String, dateOfBirth: String) async {
        // Note: callers (e.g. sendOTPVerification) already hold the action guard. Don't double-guard.
        do {
            let individualAccount = AccountRequest.CreateIndividualAccount(name: FrameObjects.AccountNameInfo(firstName: "", lastName: ""),
                                                                           email: "",
                                                                           phone: FrameObjects.AccountPhoneNumber(number: phoneNumber, countryCode: phoneCountry.dialCode),
                                                                           address: nil, birthdate: dateOfBirth, ssn: nil)
            let profile = AccountRequest.CreateAccountProfile(business: nil, individual: individualAccount)
            let termsOfService = FrameObjects.AccountTermsOfService(token: termsOfServiceToken, ipAddress: SiftManager.getIPAddress(), acceptedAt:formatter.string(from: Date()))
            let request = AccountRequest.CreateAccountRequest(accountType: .individual, termsOfService: termsOfService, profile: profile, capabilities: requiredCapabilities)
            let (account, error) = try await AccountsAPI.createAccount(request: request)
            reportError(error)

            guard let account else { return }
            self.accountId = account.id
            FrameNetworking.shared.setAccountIdIfUnset(account.id)
            return
        } catch let error {
            print(error)
        }
    }
    
    // Create new business account if no ID was previously provided to start onboarding.
    func createNewBusinessAccount() async { }

    /// Writes the confirmed personal info and terms of service onto an existing account.
    ///
    /// The active onboarding session authenticates the patch (`onb_sess_…`). Terms are omitted
    /// when this account already has an acceptance on file.
    /// - Returns: The updated account, or `nil` when the request failed.
    func updateExistingIndividualAccount() async -> FrameObjects.Account? {
        guard let accountId else { return nil }
        guard beginAction() else { return nil }
        defer { endAction() }

        do {
            let individualAccount = AccountRequest.UpdateIndividualAccount(name: FrameObjects.AccountNameInfo(firstName: createdCustomerIdentity.firstName,
                                                                                                              lastName: createdCustomerIdentity.lastName),
                                                                           email: createdCustomerIdentity.email,
                                                                           phone: FrameObjects.AccountPhoneNumber(number: createdCustomerIdentity.phoneNumber,
                                                                                                                  countryCode: phoneCountry.dialCode),
                                                                           address: createdCustomerIdentity.address,
                                                                           birthdate: createdCustomerIdentity.dateOfBirth,
                                                                           ssnLastFour: skipsSSNEntry ? nil : createdCustomerIdentity.ssn)
            let profile = AccountRequest.UpdateAccountProfile(business: nil, individual: individualAccount)
            let termsOfService = FrameObjects.AccountTermsOfService(token: termsOfServiceToken, ipAddress: SiftManager.getIPAddress(), acceptedAt: formatter.string(from: Date()))
            let request = AccountRequest.UpdateAccountRequest(termsOfService: existingAccountHasTOS ? nil : termsOfService, profile: profile)
            let (account, error) = try await AccountsAPI.updateAccountWith(accountId: accountId, request: request)
            if let error {
                AccountEventEmitter.emit(name: .profileUpdateFailed, screen: .personalInformation, detail: "\(error)")
            } else {
                AccountEventEmitter.emit(name: .profileUpdated, screen: .personalInformation)
            }
            reportError(error)
            if let capabilities = account?.capabilities {
                self.identityDocumentRequired = Self.requiresIdentityDocument(capabilities)
                self.correctedKycDetailsRequired = Self.requiresCorrectedKycDetails(capabilities)
            }
            return account
        } catch let error {
            print(error)
        }
        return nil
    }

    /// Copies the one-time prefill off a phone-verification confirm. A replay has no profile.
    private func applyConfirmedPrefill(_ response: PhoneOTPVerificationConfirmResponse?) {
        guard response?.prefillStatus == "prefilled", let profile = response?.profile?.individual else { return }
        let profileAddress = FrameObjects.BillingAddress(city: profile.address?.city, country: profile.address?.country,
                                                         state: profile.address?.state, postalCode: profile.address?.postalCode ?? "",
                                                         addressLine1: profile.address?.addressLine1, addressLine2: profile.address?.addressLine2)
        self.createdCustomerIdentity = CustomerIdentityRequest.CreateCustomerIdentityRequest(firstName: profile.name?.firstName ?? "",
                                                                                             lastName: profile.name?.lastName ?? "",
                                                                                             dateOfBirth: profile.birthdate ?? "",
                                                                                             email: profile.email ?? "",
                                                                                             phoneNumber: profile.phone?.number ?? profile.phoneNumber ?? "",
                                                                                             ssn: profile.ssnLastFour ?? "",
                                                                                             address: profileAddress)
        if let firstName = profile.name?.firstName, let lastName = profile.name?.lastName {
            self.proveUserInfo = ProveUserInfo(firstName: firstName, lastName: lastName)
        }
    }

    func generateTermsOfServiceToken() async {
        do {
            let (response, error) = try await TermsOfServiceAPI.createToken()
            if let error {
                AccountEventEmitter.emit(name: .termsOfServiceTokenFailed, screen: .termsOfService, detail: "\(error)")
            }
            self.termsOfServiceToken = response?.token
        } catch let error {
            print(error)
        }
    }

    // Start Phone Verification OTP Flow (Prove or Twilio)
    func sendOTPVerification(phoneNumber: String, dateOfBirth: String) async {
        guard beginAction() else { return }
        defer { endAction() }

        AccountEventEmitter.emit(name: .phoneVerificationStarted, screen: .phoneVerification)

        if accountId == nil {
            await createEmptyIndividualAccount(phoneNumber: phoneNumber, dateOfBirth: dateOfBirth)
        }
        guard let accountId else { return }

        do {
            guard let response = try await createPhoneVerification(accountId: accountId, phoneNumber: phoneNumber, dateOfBirth: dateOfBirth) else { return }

            guard let proveAuthToken = response.proveAuthToken else {
                // Twilio flow: SMS sent, show OTP entry screen
                AccountEventEmitter.emit(name: .phoneCodeSent, screen: .phoneVerification)
                pendingTwilioVerificationId = response.id
                pendingTwilioVerificationAccountId = accountId
                return
            }

            // Prove flow: run SDK, then confirm with verificationId from create response
            AccountEventEmitter.emit(name: .silentPhoneAuthStarted, screen: .phoneVerification, detail: AccountEventDetail.proveProvider)
            proveOTPCancelledByUser = false
            proveOTPWasRequested = false
            do {
                _ = try await runProveAuth(accountId: accountId, verificationId: response.id, authToken: proveAuthToken)
            } catch let proveError {
                await fallBackToTwilio(after: proveError, accountId: accountId, phoneNumber: phoneNumber, dateOfBirth: dateOfBirth)
                return
            }
            AccountEventEmitter.emit(name: .silentPhoneAuthCompleted, screen: .phoneVerification, detail: AccountEventDetail.proveProvider)
            if proveUserInfo == nil {
                self.proveUserInfo = ProveUserInfo(firstName: "", lastName: "")
            }
            await checkExistingAccount()
        } catch let error {
            print(error)
            reportError(.unknownError)
        }
    }

    /// Creates a phone verification, reporting any returned error to the applicant.
    /// - Returns: The created verification, or `nil` when the request failed.
    private func createPhoneVerification(accountId: String, phoneNumber: String, dateOfBirth: String) async throws -> PhoneOTPVerificationCreateResponse? {
        let (response, error) = try await PhoneOTPVerificationAPI.createVerification(accountId: accountId, phoneNumber: phoneNumber, dateOfBirth: dateOfBirth)
        if let error {
            AccountEventEmitter.emit(name: .phoneCodeSendFailed, screen: .phoneVerification, detail: "\(error)")
        }
        reportError(error)
        return response
    }

    /// Runs the Prove SDK against `authToken`, confirming with the backend on success.
    private func runProveAuth(accountId: String, verificationId: String, authToken: String) async throws -> Bool {
        let confirmHandler: ProveConfirmHandler = { [weak self] accountId, verificationId in
            let (response, networkingError) = try await PhoneOTPVerificationAPI.confirmVerification(accountId: accountId, verificationId: verificationId)
            if let networkingError { throw networkingError }
            await MainActor.run { self?.applyConfirmedPrefill(response) }
        }
        let proveService = ProveAuthService(accountId: accountId, verificationId: verificationId, confirmHandler: confirmHandler, otpProvider: { [weak self] in
            await self?.requestProveOTP()
        })
        return try await proveService.authenticateWith(authToken: authToken)
    }

    /// Recovers from a failed Prove attempt by creating a second verification, which the backend
    /// routes to Twilio.
    ///
    /// The fallback is decided server-side at create: a recent Prove attempt on this number that
    /// never verified sends the retry to Twilio with no `prove_auth_token`, so the recovery is
    /// simply to create again rather than to interpret the failure. Re-creating is what the
    /// backend's own end-to-end contract expects — create → refused confirm → create → confirm.
    ///
    /// A cancel is not a failure to recover from: the applicant dismissed the sheet and is
    /// returned to the phone form, where tapping Continue starts this over.
    private func fallBackToTwilio(after proveError: Error, accountId: String, phoneNumber: String, dateOfBirth: String) async {
        guard !proveOTPCancelledByUser else {
            proveOTPCancelledByUser = false
            return
        }

        AccountEventEmitter.emit(name: .silentPhoneAuthFallback, screen: .phoneVerification, detail: "\(proveError)")

        // An applicant who was asked for a Prove code is looking at a code-entry screen (or just
        // watched it dismiss on submit). Keeping them on one is what makes this read as "that
        // code failed, here's a new one" rather than as the screen disappearing on them.
        let applicantWasEnteringACode = proveOTPWasRequested
        let retry = try? await createPhoneVerification(accountId: accountId, phoneNumber: phoneNumber, dateOfBirth: dateOfBirth)

        // Only a Twilio verification can be confirmed with a typed code. A retry that comes back
        // on Prove again (or not at all) has no code-entry path, so report the original failure
        // rather than stranding the applicant on a screen that cannot succeed.
        guard let retry, retry.proveAuthToken == nil else {
            dismissProveOTPSheet()
            AccountEventEmitter.emit(name: .silentPhoneAuthFailed, screen: .phoneVerification,
                                     detail: "terminal failure after fallback also failed: \(proveError)")
            reportProveFailure(proveError)
            return
        }

        pendingTwilioVerificationId = retry.id
        pendingTwilioVerificationAccountId = accountId

        // Re-present the sheet as Twilio entry for an applicant already mid-code. One who never
        // saw it (silent Prove auth) has no sheet to keep, and reaches the same code screen via
        // the phone form's existing `pendingTwilioVerificationId` branch.
        if applicantWasEnteringACode {
            proveSheetFellBackToTwilio = true
            showProveOTPEntry = true
        }

        FrameToastCenter.shared.show("Phone verification service failed. We've sent a second code — please try again.")
    }

    /// Closes the Prove OTP sheet without resuming a continuation — the flow, not the applicant,
    /// is ending the Prove attempt. ``cancelProveOTP`` is the applicant-driven counterpart, and
    /// the one that must resume the continuation the Prove SDK is waiting on.
    func dismissProveOTPSheet() {
        showProveOTPEntry = false
        proveSheetFellBackToTwilio = false
    }

    /// Surfaces a failed Prove authentication to the applicant.
    ///
    /// Prove failure previously fell into a `print`-only `catch`, which left the screen on the
    /// phone form with no message and no way forward but to re-tap Continue. Reached only when
    /// the Twilio fallback could not be established, so this is the applicant's last word on the
    /// attempt. A `NetworkingError` came from the confirm call inside ``ProveConfirmHandler`` and
    /// already carries a server message; anything else is a Prove SDK error and gets generic copy.
    private func reportProveFailure(_ error: Error) {
        print(error)
        // A Prove SDK error isn't a NetworkingError, so it falls through to the generic copy.
        let networkingError = (error as? NetworkingError) ?? .unknownError
        FrameToastCenter.shared.show(networkingError.toastMessage(fallback: "We couldn't verify your phone number. Please try again."))
    }

    /// Confirm Twilio OTP when user submits code on SecurePMVerificationView (phone type).
    ///
    /// On failure the pending verification is left intact so the applicant can retry the same
    /// verification with a corrected code rather than being sent back to start a new one.
    ///
    /// - Returns: `true` when the code was accepted.
    func confirmTwilioOTP(code: String) async -> Bool {
        guard let accountId = pendingTwilioVerificationAccountId,
              let verificationId = pendingTwilioVerificationId else { return false }
        guard beginAction() else { return false }
        defer { endAction() }

        do {
            let (response, networkingError) = try await PhoneOTPVerificationAPI.confirmVerification(accountId: accountId, verificationId: verificationId, code: code)
            if let networkingError {
                AccountEventEmitter.emit(name: .phoneCodeIncorrect, screen: .phoneVerification)
                reportError(networkingError)
                return false
            }
            AccountEventEmitter.emit(name: .phoneVerified, screen: .phoneVerification)
            applyConfirmedPrefill(response)
            if proveUserInfo == nil {
                self.proveUserInfo = ProveUserInfo(firstName: "", lastName: "")
            }
            self.pendingTwilioVerificationId = nil
            self.pendingTwilioVerificationAccountId = nil
            await checkExistingAccount()
            return true
        } catch let error {
            print(error)
            reportError(.unknownError)
            return false
        }
    }
    
    /// Called by otpProvider when Prove needs OTP. Suspends until user submits or cancels.
    /// Releases `isPerformingAction` while the OTP sheet is up so the submit button isn't
    /// stuck in loading state, then re-acquires it on submit/cancel.
    func requestProveOTP() async -> String? {
        endAction()
        let code = await withCheckedContinuation { continuation in
            self.proveOTPContinuation = continuation
            self.proveOTPWasRequested = true
            self.showProveOTPEntry = true
        }
        _ = beginAction()
        return code
    }

    /// Called when user submits OTP from the Prove OTP sheet.
    func submitProveOTP(_ code: String) {
        proveOTPContinuation?.resume(returning: code)
        proveOTPContinuation = nil
        showProveOTPEntry = false
    }

    /// Called when user cancels the Prove OTP sheet.
    func cancelProveOTP() {
        guard proveOTPContinuation != nil else { return }
        AccountEventEmitter.emit(name: .phoneCodeEntryCancelled, screen: .phoneVerification)
        proveOTPCancelledByUser = true
        proveOTPContinuation?.resume(returning: nil)
        proveOTPContinuation = nil
        showProveOTPEntry = false
    }
    
    /// Loads this account's saved methods with the onboarding client secret and splits them into
    /// `paymentMethods` (cards) and `payoutMethods` (bank accounts).
    func loadExistingPaymentMethods() async {
        guard let accountId, let onboardingClientSecret, !onboardingClientSecret.isEmpty else { return }

        do {
            let (paymentMethodResponse, error) = try await PaymentMethodsAPI.getPaymentMethodsWithAccount(
                accountId: accountId,
                clientSecret: onboardingClientSecret
            )
            if let error {
                reportSavedPaymentMethodsLoadFailure(error)
            }
            if let methods = paymentMethodResponse?.data {
                self.paymentMethods = methods.filter { $0.card != nil }
                self.payoutMethods = methods.filter { $0.ach != nil }
            }
        } catch {
            reportSavedPaymentMethodsLoadFailure(error)
        }
    }

    private func reportSavedPaymentMethodsLoadFailure(_ error: Error) {
        AccountEventEmitter.emit(name: .savedPaymentMethodsLoadFailed, screen: .paymentMethod, detail: "\(error)")
        FrameToastCenter.shared.show((error as? NetworkingError)?.toastMessage() ?? "Error: Something went wrong. Please try again.")
    }

    // Add new payment method to customer object
    func addNewPaymentMethod() async {
        guard beginAction() else { return }
        defer { endAction() }

        do {
            let request = PaymentMethodRequest.CreateCardPaymentMethodRequest(cardNumber: cardData.card.number,
                                                                              expMonth: cardData.card.expMonth,
                                                                              expYear: cardData.card.expYear,
                                                                              cvc: cardData.card.cvc,
                                                                              customer: nil,
                                                                              account: accountId,
                                                                              billing: createdBillingAddress)
            let (paymentMethod, error) = try await PaymentMethodsAPI.createCardPaymentMethod(request: request, encryptData: false)
            if let error {
                AccountEventEmitter.emit(name: .paymentMethodAddFailed, screen: .paymentMethod, detail: "\(error)")
            }
            reportError(error)

            if let paymentMethod {
                AccountEventEmitter.emit(name: .paymentMethodAdded, screen: .paymentMethod)
                self.selectedPaymentMethod = paymentMethod
                self.paymentMethods.append(paymentMethod)

                self.clearAccountDetails()
            }
        } catch let error {
            print(error)
        }
    }

    /// A client credential cannot patch a payment method. Billing goes on the create request.
    func updatePaymentMethod() async {
        FrameToastCenter.shared.show("This card's billing address can't be updated here.")
    }
    
    /// Elects `payoutMethod` as the account's payout destination (its "primary" bank).
    ///
    /// Callers already hold `beginAction()`, so this does not re-acquire it — it is not reentrant
    /// and would refuse.
    ///
    /// - Parameter payoutMethod: The ACH payment method to make primary.
    /// - Returns: `true` when the election succeeded.
    @discardableResult
    func electPayoutMethod(_ payoutMethod: FrameObjects.PaymentMethod) async -> Bool {
        guard let accountId else { return false }

        do {
            let request = AccountRequest.ElectPayoutMethodRequest(paymentMethodId: payoutMethod.id)
            let (account, error) = try await AccountsAPI.electPayoutMethod(accountId: accountId, request: request)
            if let error {
                AccountEventEmitter.emit(name: .payoutMethodElectionFailed, screen: .payoutMethod, detail: "\(error)")
            }
            reportError(error)

            // A failure must not leave the UI showing this bank as primary.
            guard error == nil, let account else { return false }

            AccountEventEmitter.emit(name: .payoutMethodElected, screen: .payoutMethod, detail: AccountEventDetail.payoutMethodSetAsPrimary)
            self.primaryPayoutMethodId = account.payoutPaymentMethodId ?? payoutMethod.id
            return true
        } catch let error {
            print(error)
            return false
        }
    }

    // Add new payout method to customer object
    func addNewPayoutMethod() async {
        guard beginAction() else { return }
        defer { endAction() }

        do {
            let request = PaymentMethodRequest.CreateACHPaymentMethodRequest(accountType: bankAccount.accountType ?? .checking,
                                                                             accountNumber: bankAccount.accountNumber ?? "",
                                                                             routingNumber: bankAccount.routingNumber ?? "",
                                                                             customer: nil,
                                                                             account: accountId,
                                                                             billing: nil)
            let (payoutMethod, error) = try await PaymentMethodsAPI.createACHPaymentMethod(request: request)
            if let error {
                AccountEventEmitter.emit(name: .payoutMethodAddFailed, screen: .payoutMethod, detail: "\(error)")
            }
            reportError(error)

            if let payoutMethod {
                AccountEventEmitter.emit(name: .payoutMethodAdded, screen: .payoutMethod, detail: AccountEventDetail.payoutMethodManualACHPath)
                self.selectedPayoutMethod = payoutMethod
                self.payoutMethods.append(payoutMethod)

                await self.electPayoutMethod(payoutMethod)

                self.clearAccountDetails()
            }
        } catch let error {
            print(error)
        }
    }

    // Fetch Plaid link token and open the Plaid Link UI
    func openPlaidLink(from viewController: UIViewController, onSuccess: @escaping () -> Void) async {
        guard let accountId else { return }
        guard beginAction() else { return }
        AccountEventEmitter.emit(name: .bankLinkStarted, screen: .payoutMethod, detail: AccountEventDetail.plaidProvider)
        // The action stays active until Plaid's onSuccess/onExit/error callback resolves the flow.
        do {
            let (response, error) = try await AccountsAPI.getPlaidLinkToken(accountId: accountId)
            reportError(error)
            guard let token = response?.linkToken else {
                if let error {
                    AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod, detail: "\(error)")
                }
                endAction()
                return
            }
            var config = LinkTokenConfiguration(token: token) { [weak self] success in
                Task { @MainActor in
                    guard let self,
                          let account = success.metadata.accounts.first,
                          !account.id.isEmpty else {
                        self?.endAction()
                        return
                    }
                    // handlePlaidSuccess re-enters; clear the flag first so it can re-acquire.
                    self.endAction()
                    await self.handlePlaidSuccess(
                        publicToken: success.publicToken,
                        plaidAccountId: account.id,
                        institutionName: success.metadata.institution.name,
                        subtype: account.subtype.description
                    )
                    onSuccess()
                }
            }
            config.onExit = { [weak self] (exit: LinkExit) in
                Task { @MainActor in
                    self?.endAction()
                }
                if let error = exit.error {
                    AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod,
                                             detail: error.displayMessage ?? String(describing: error.errorCode))
                    print("Plaid Link exited with error: \(error.displayMessage ?? String(describing: error.errorCode))")
                } else {
                    AccountEventEmitter.emit(name: .bankLinkCancelled, screen: .payoutMethod, detail: AccountEventDetail.plaidUserDismissed)
                }
            }
            let result = Plaid.create(config)
            switch result {
            case .success(let handler):
                self.plaidHandler = handler
                handler.open(presentUsing: .viewController(viewController))
            case .failure(let error):
                AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod, detail: error.localizedDescription)
                endAction()
                print("Plaid.create failed: \(error.localizedDescription)")
            }
        } catch let error {
            endAction()
            print(error)
        }
    }

    // Present the Quiltt Connector, or Plaid Link while the backend has Quiltt off for this account
    func openQuilttConnector(from viewController: UIViewController, onSuccess: @escaping () -> Void) async {
        guard let accountId else { return }
        guard beginAction() else { return }
        // The action stays active until the Connector's exit callback resolves the flow.
        do {
            let (session, error) = try await AccountsAPI.getBankLinkSession(accountId: accountId)
            if case .serverError(_, let description)? = error, description.contains("bank_linking_unavailable") {
                endAction()
                await openPlaidLink(from: viewController, onSuccess: onSuccess)
                return
            }
            reportError(error)
            guard let session else {
                if let error {
                    AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod, detail: "\(error)")
                }
                endAction()
                return
            }
            AccountEventEmitter.emit(name: .bankLinkStarted, screen: .payoutMethod, detail: AccountEventDetail.quilttProvider)
            let connector = QuilttConnector()
            connector.authenticate(token: session.sessionToken)
            let config = QuilttConnectorConnectConfiguration(
                connectorId: session.connectorId,
                appLauncherUrl: Self.quilttAppLauncherUrl
            )
            let connectorWebView = connector.connect(
                config: config,
                onExitSuccess: { [weak self] metadata in
                    Task { @MainActor in
                        viewController.dismiss(animated: true)
                        guard let self else { return }
                        guard let connectionId = metadata.connectionId else {
                            AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod, detail: AccountEventDetail.quilttExitError)
                            self.endAction()
                            return
                        }
                        self.endAction()
                        await self.handleQuilttSuccess(connectionId: connectionId)
                        onSuccess()
                    }
                },
                onExitAbort: { [weak self] _ in
                    Task { @MainActor in
                        viewController.dismiss(animated: true)
                        AccountEventEmitter.emit(name: .bankLinkCancelled, screen: .payoutMethod, detail: AccountEventDetail.quilttUserAborted)
                        self?.endAction()
                    }
                },
                onExitError: { [weak self] _ in
                    Task { @MainActor in
                        viewController.dismiss(animated: true)
                        AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod, detail: AccountEventDetail.quilttExitError)
                        self?.endAction()
                    }
                }
            )
            viewController.present(QuilttConnectorViewController(connectorWebView: connectorWebView), animated: true)
        } catch let error {
            endAction()
            print(error)
        }
    }

    // TODO(FRA-8535): Replace with the Universal Link domain once the backend confirms it.
    private static let quilttAppLauncherUrl = "https://REPLACE-WITH-UNIVERSAL-LINK-DOMAIN"

    // Attach the Connector's connection to the account and elect it as the payout method
    func handleQuilttSuccess(connectionId: String) async {
        guard let accountId else { return }
        guard beginAction() else { return }
        defer { endAction() }
        do {
            let request = PaymentMethodRequest.ConnectBankPaymentMethodRequest(
                account: accountId,
                connectionId: connectionId
            )
            let (payoutMethod, error) = try await PaymentMethodsAPI.connectBankPaymentMethod(request: request)
            if let error {
                AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod, detail: "\(error)")
            }
            reportError(error)
            if let payoutMethod {
                AccountEventEmitter.emit(name: .bankLinkCompleted, screen: .payoutMethod, detail: AccountEventDetail.quilttProvider)
                self.selectedPayoutMethod = payoutMethod
                self.payoutMethods.append(payoutMethod)
                await self.electPayoutMethod(payoutMethod)
                self.clearAccountDetails()
            }
        } catch let error {
            print(error)
        }
    }

    // Handle successful Plaid bank connection
    func handlePlaidSuccess(publicToken: String, plaidAccountId: String, institutionName: String?, subtype: String?) async {
        guard let accountId else { return }
        guard beginAction() else { return }
        defer { endAction() }
        do {
            let request = PaymentMethodRequest.ConnectPlaidBankAccountRequest(
                account: accountId,
                publicToken: publicToken,
                accountId: plaidAccountId,
                institutionName: institutionName,
                subtype: subtype
            )
            let (payoutMethod, error) = try await PaymentMethodsAPI.connectPlaidBankAccount(request: request)
            if let error {
                AccountEventEmitter.emit(name: .bankLinkFailed, screen: .payoutMethod, detail: "\(error)")
            }
            reportError(error)
            if let payoutMethod {
                AccountEventEmitter.emit(name: .bankLinkCompleted, screen: .payoutMethod, detail: AccountEventDetail.plaidProvider)
                self.selectedPayoutMethod = payoutMethod
                self.payoutMethods.append(payoutMethod)
                await self.electPayoutMethod(payoutMethod)
                self.clearAccountDetails()
            }
        } catch let error {
            print(error)
        }
    }

    /// Submits the personal-information step, running government-ID verification first when the
    /// account requires it.
    ///
    /// See `governmentIdRequired` for what makes it required. Skipped when the applicant already
    /// verified this session or on a previous visit.
    ///
    /// - Parameter viewController: The view controller to present the Persona UI from.
    /// - Returns: How the step ended — see ``StepResult``.
    func submitPersonalInformation(from viewController: UIViewController) async -> StepResult {
        let account: FrameObjects.Account?
        if accountType == .business {
            guard await submitBusinessOwner() else { return .stay }
            account = await reloadAccount()
        } else {
            account = accountId == nil
                ? await createIndividualAccount()
                : await updateExistingIndividualAccount()
        }

        if let capabilities = account?.capabilities {
            self.identityDocumentRequired = Self.requiresIdentityDocument(capabilities)
            self.correctedKycDetailsRequired = Self.requiresCorrectedKycDetails(capabilities)
        }

        // Submission failed — the create/update path already surfaced a toast. Stay on the step
        // rather than advancing past data the API never accepted.
        guard let account else { return .stay }

        // Nothing left that the applicant can act on — Persona would launch against a capability
        // that cannot be granted, so the Continue button would never do anything.
        if let blocked = blockedOutcome(for: account) { return .blocked(blocked) }

        guard governmentIdRequired, !identityVerifiedViaGovId else { return .advance }

        // Persona runs under its own beginAction() guard, which the submission above has released.
        // Awaited back to back on the main actor so `isPerformingAction` is never observably false
        // while Persona covers the container — see the cancel guard in OnboardingContainerView's
        // .onDisappear.
        await verifyIdentityWithoutSsn(from: viewController)

        // Cancel, decline, pending, and error all leave the flag false and have already toasted.
        return identityVerifiedViaGovId ? .advance : .stay
    }

    /// Ends onboarding early, truncating the flow to the step it now ends on so the container's
    /// "is this the last step" check completes rather than advancing into steps that lead nowhere.
    /// - Returns: `true` when the terminal screen is showing; `false` when the host takes its own,
    ///   leaving the caller to finish the flow.
    @discardableResult
    func concludeOnboarding(with outcome: OnboardingOutcome) -> Bool {
        self.finalOutcome = outcome

        // Without a completion screen there is nothing to land on, so end the flow on the step the
        // applicant is already looking at — the caller then finishes it.
        let finalStep: OnboardingFlow = showCompletionScreen ? .verificationSubmitted : currentStep
        self.onboardingFlow = [finalStep]
        self.progressiveSteps = [finalStep]
        self.currentStep = finalStep
        return showCompletionScreen
    }

    /// The outcome to end on when this account has no road left, or `nil` while one remains — a dead
    /// end is a capability that still blocks onboarding but lists no work the applicant can do.
    private func blockedOutcome(for account: FrameObjects.Account) -> OnboardingOutcome? {
        guard let capabilities = account.capabilities else { return nil }

        // Nothing outstanding is success or a verdict still settling — both belong to the end-of-flow resolve.
        let outstanding = capabilities.filter { $0.isOutstanding }
        guard !outstanding.isEmpty else { return nil }
        guard outstanding.allSatisfy({ !$0.hasActionableRequirements }) else { return nil }


        // An in-flight run also reports nothing due, so conclude only on a stated verdict.
        let outcome = OnboardingOutcome.resolve(from: capabilities, required: originallyRequiredCapabilities)
        switch outcome {
        case .declined, .actionRequired:
            AccountEventEmitter.emit(name: .onboardingBlocked, screen: .onboarding,
                                     detail: AccountEventDetail.onboardingBlockedNothingActionable)
            self.finalOutcome = outcome
            return outcome
        case .approved, .pendingReview:
            return nil
        }
    }

    /// No-SSN identity verification: create a Persona inquiry server-side, present the Persona SDK
    /// against it, then confirm the result with the Frame backend.
    ///
    /// Persona's client-side completion is best-effort, so the `/idv/complete` response is treated
    /// as the source of truth for flipping `identityVerifiedViaGovId`. A cancel, a Persona error,
    /// or a non-verified / pending server response leaves the applicant un-verified so they can
    /// retry or fall back to entering an SSN.
    ///
    /// - Parameter viewController: The view controller to present the Persona UI from.
    func verifyIdentityWithoutSsn(from viewController: UIViewController) async {
        guard beginAction() else { return }
        defer { endAction() }

        do {
            // 1. Server pre-creates the Persona inquiry and returns its id. On error, surface the
            //    toast and stop — don't launch Persona against a possibly-invalid inquiry.
            let (session, sessionError) = try await IdentityVerificationAPI.createSession()
            guard sessionError == nil, let inquiryId = session?.inquiryId else {
                reportError(sessionError)
                return
            }

            // 1a. Pre-existing accounts may already have an approved inquiry. An approved inquiry is
            //     terminal — the Persona SDK can't open a session on it and errors out. Ask the
            //     backend first (it reads status from Persona's API, which works on terminal
            //     inquiries); if already verified, skip Persona entirely. A nil/false result means
            //     not-yet-verified, so fall through and run the Persona flow as normal.
            let (existing, existingError) = try await IdentityVerificationAPI.complete(inquiryId: inquiryId)
            if existingError == nil, existing?.verified == true {
                AccountEventEmitter.emit(name: .stepUpAlreadyVerified, screen: .identityVerification,
                                         detail: AccountEventDetail.stepUpAlreadyVerifiedShortCircuit)
                self.personaInquiryId = inquiryId
                self.identityVerifiedViaGovId = true
                return
            }

            // 2. Launch the Persona SDK against the pre-created inquiry.
            AccountEventEmitter.emit(name: .stepUpStarted, screen: .identityVerification, detail: AccountEventDetail.personaProvider)
            let service = PersonaService(inquiryId: inquiryId)
            self.personaService = service
            let outcome = try await service.start(from: viewController)
            self.personaService = nil

            // A cancel is a normal, non-error exit — leave the applicant un-verified. Every other
            // exit from this method toasts, so say something here too: when verification is
            // required, a silent return leaves the Continue button looking dead.
            guard case .completed = outcome else {
                AccountEventEmitter.emit(name: .stepUpCancelled, screen: .identityVerification,
                                         detail: AccountEventDetail.stepUpCancelledByUser)
                FrameToastCenter.shared.show("Identity verification was cancelled.")
                return
            }

            // 3. Confirm with the backend — the authoritative verification result. A response that
            //    doesn't decode leaves `verified` nil, which is treated as pending, never verified.
            let (completion, completeError) = try await IdentityVerificationAPI.complete(inquiryId: inquiryId)
            guard completeError == nil else {
                AccountEventEmitter.emit(name: .stepUpUnavailable, screen: .identityVerification,
                                         detail: "category: transient / provider_error — \(String(describing: completeError))")
                reportError(completeError)
                return
            }
            if completion?.verified == true {
                AccountEventEmitter.emit(name: .stepUpCompleted, screen: .identityVerification)
                self.personaInquiryId = inquiryId
                self.identityVerifiedViaGovId = true
            } else {
                // Say which failure it was: telling a terminally-declined applicant to try again
                // sends them round a loop that cannot succeed.
                Self.emitStepUpFailure(for: completion)
                FrameToastCenter.shared.show(Self.idvFailureMessage(for: completion))
            }
        } catch let error {
            self.personaService = nil
            print(error)
            AccountEventEmitter.emit(name: .stepUpFailed, screen: .identityVerification, detail: "\(error)")
            // A throw here (Persona SDK failure, transport error) is otherwise invisible. When
            // verification gates the step, the applicant needs to know why they can't continue.
            FrameToastCenter.shared.show("We couldn't verify your identity. Please try again or enter your Social Security Number.")
        }
    }

    /// Maps an IDV completion's category/status to the matching catalog step-up event, mirroring
    /// ``idvFailureMessage(for:)``'s own switch.
    nonisolated private static func emitStepUpFailure(for completion: IDVCompleteResponse?) {
        switch completion?.category {
        case "terminal":
            AccountEventEmitter.emit(name: .stepUpDeclined, screen: .identityVerification, detail: AccountEventDetail.stepUpCategoryTerminal)
            return
        case "review":
            AccountEventEmitter.emit(name: .stepUpNeedsReview, screen: .identityVerification, detail: AccountEventDetail.stepUpCategoryReview)
            return
        case "retriable_with_new_data":
            AccountEventEmitter.emit(name: .stepUpDataMismatch, screen: .identityVerification,
                                     detail: AccountEventDetail.stepUpCategoryRetriableWithNewData)
            return
        case "step_up":
            AccountEventEmitter.emit(name: .stepUpEscalated, screen: .identityVerification,
                                     detail: AccountEventDetail.stepUpCategoryStepUpEscalated)
            return
        case "transient":
            AccountEventEmitter.emit(name: .stepUpUnavailable, screen: .identityVerification,
                                     detail: AccountEventDetail.stepUpCategoryTransientProviderError)
            return
        default:
            break
        }

        switch completion?.status {
        case "declined", "failed":
            AccountEventEmitter.emit(name: .stepUpDeclined, screen: .identityVerification, detail: AccountEventDetail.stepUpCategoryTerminal)
        case "needs_review":
            AccountEventEmitter.emit(name: .stepUpNeedsReview, screen: .identityVerification, detail: AccountEventDetail.stepUpCategoryReview)
        default:
            AccountEventEmitter.emit(name: .stepUpFailed, screen: .identityVerification,
                                     detail: "generic bucket — status: \(completion?.status ?? "unknown")")
        }
    }

    /// What to tell an applicant whose verification didn't come back verified. `category` decides;
    /// `status` is the fallback when the KYC run has no conclusion to offer.
    nonisolated static func idvFailureMessage(for completion: IDVCompleteResponse?) -> String {
        switch completion?.category {
        case "terminal":
            return "We couldn't verify your identity. Please contact support if you think this is a mistake."
        case "review":
            return "Your verification is in review. We'll be in touch once it's complete."
        case "retriable_with_new_data":
            return "Some of your details didn't match. Please check them and try again."
        case "step_up":
            return "We need a government ID to finish verifying your identity."
        case "transient":
            return "We couldn't complete the check just now. Please try again."
        default:
            break
        }

        switch completion?.status {
        case "declined", "failed":
            return "We couldn't verify your identity. Please contact support if you think this is a mistake."
        case "needs_review":
            return "Your verification is in review. We'll be in touch once it's complete."
        default:
            return "We couldn't verify your identity. Please try again or enter your Social Security Number."
        }
    }

    /// Clears the government-ID verified state so the applicant can re-enter an SSN or re-run
    /// verification. Restores the SSN row and the "I don't have a social security number" button.
    func resetIdentityVerification() {
        identityVerifiedViaGovId = false
        personaInquiryId = nil
    }

    /// Opens a 3D Secure verification for the selected card, recovering the in-flight one when
    /// the API reports a verification already exists.
    func start3DSecureProcess() async {
        guard let paymentMethodId = selectedPaymentMethod?.id else { return }
        guard beginAction() else { return }
        defer { endAction() }

        let request = ThreeDSecureRequests.CreateThreeDSecureVerification(paymentMethodId: paymentMethodId)

        do {
            let (verification, verificationError, _) = try await ThreeDSecureVerificationsAPI.create3DSecureVerification(request: request)
            if let verification {
                paymentMethodVerification = verification
            } else if let verificationError, let verificationId = verificationError.error.existingIntentId {
                await retrieveExistingThreeDSecureVerification(verificationId: verificationId)
            }
        } catch let error {
            print(error)
        }
    }

    /// Loads the current state of an in-flight verification, including the challenge URL the
    /// cardholder is sent to.
    private func retrieveExistingThreeDSecureVerification(verificationId: String) async {
        do {
            let (verification, _) = try await ThreeDSecureVerificationsAPI.retrieve3DSecureVerification(verificationId: verificationId)
            if let verification {
                paymentMethodVerification = verification
            }
        } catch let error {
            print(error)
        }
    }

    func errorBinding(_ field: OnboardingField) -> Binding<String?> {
        Binding(
            get: { [weak self] in self?.fieldErrors[field] },
            set: { [weak self] new in self?.fieldErrors[field] = new }
        )
    }

    /// Replaces all errors for the given group with `errors`, leaving fields in other groups
    /// untouched. Returns whether `errors` is empty.
    @discardableResult
    private func applyValidation(group: OnboardingFieldGroup, errors: [OnboardingField: String]) -> Bool {
        var merged = fieldErrors.filter { $0.key.group != group }
        merged.merge(errors) { _, new in new }
        fieldErrors = merged
        return errors.isEmpty
    }

    @discardableResult
    func validateAllPhoneAuth() -> Bool {
        var errors: [OnboardingField: String] = [:]

        if let err = Validators.validatePhoneE164(authPhoneNumber, regionCode: phoneCountry.alpha2) {
            errors[.authPhone] = err
        }

        if requiredCapabilities.contains(.kycPrefill) {
            if let err = Validators.validateDateOfBirth(year: authBirthYear, month: authBirthMonth, day: authBirthDay) {
                errors[.authBirthMonth] = err
                errors[.authBirthDay] = err
                errors[.authBirthYear] = err
            }
        }

        return applyValidation(group: .phoneAuth, errors: errors)
    }


    func clearAccountDetails() {
        self.cardData = PaymentCardData()
        self.bankAccount = FrameObjects.BankAccount()
        self.createdBillingAddress = FrameObjects.BillingAddress(country: AvailableCountry.defaultCountry.alpha2Code, postalCode: "")
    }

    /// Append a wallet-created payment method (Apple Pay) to the in-memory list and select it.
    /// Used by `AddPaymentMethodView` after a successful `FrameApplePayButton` `.addToOwner` flow.
    func appendNewlyAddedPaymentMethod(_ paymentMethod: FrameObjects.PaymentMethod) {
        self.selectedPaymentMethod = paymentMethod
        self.paymentMethods.append(paymentMethod)
    }

    /// Re-entrancy guard for user-initiated network actions. Returns false when an action is
    /// already in flight; otherwise flips `isPerformingAction` to true so the caller can begin.
    /// Callers must pair every successful `beginAction()` call with `endAction()` (use defer).
    @discardableResult
    private func beginAction() -> Bool {
        guard !isPerformingAction else { return false }
        isPerformingAction = true
        return true
    }

    private func endAction() {
        isPerformingAction = false
    }

    func reloadAccount() async -> FrameObjects.Account? {
        guard let accountId, !accountId.isEmpty else { return nil }
        do {
            let (account, error) = try await AccountsAPI.getAccountWith(accountId: accountId)
            reportError(error)
            return account
        } catch {
            reportCaughtError(error)
            return nil
        }
    }

    func submitBusinessOwner() async -> Bool {
        guard let accountId, !accountId.isEmpty else {
            reportUserError("Business onboarding needs an existing business account.")
            return false
        }
        guard let businessRole else {
            businessRoleError = "Select your role"
            reportUserError("Select your role.")
            return false
        }
        businessRoleError = nil
        guard beginAction() else { return false }
        defer { endAction() }

        let identity = createdCustomerIdentity
        let address = identity.address
        let request = BeneficialOwners.WriteRequest(
            firstName: identity.firstName.nonEmpty,
            lastName: identity.lastName.nonEmpty,
            email: identity.email.nonEmpty,
            dob: identity.dateOfBirth.nonEmpty,
            ssnLastFour: skipsSSNEntry ? nil : identity.ssn.nonEmpty,
            phoneNumber: identity.phoneNumber.nonEmpty,
            phoneCountryCode: phoneCountry.dialCode,
            addressLine1: address.addressLine1?.nonEmpty,
            addressLine2: address.addressLine2?.nonEmpty,
            city: address.city?.nonEmpty,
            state: address.state?.nonEmpty,
            postalCode: address.postalCode.nonEmpty,
            country: address.country?.nonEmpty,
            roles: [businessRole.rawValue],
            invite: false
        )
        do {
            let existingId: String?
            if let submittedBusinessOwnerId {
                existingId = submittedBusinessOwnerId
            } else {
                let (owners, listError) = try await BeneficialOwnersAPI.list(accountId: accountId)
                if listError != nil {
                    reportError(listError)
                    return false
                }
                existingId = owners?.data?.first {
                    $0.email?.caseInsensitiveCompare(identity.email) == .orderedSame
                }?.id
            }
            let written: BeneficialOwners.Owner?
            let error: NetworkingError?
            if let existingId {
                (written, error) = try await BeneficialOwnersAPI.update(accountId: accountId, ownerId: existingId, request: request)
            } else {
                (written, error) = try await BeneficialOwnersAPI.create(accountId: accountId, request: request)
            }
            reportError(error)
            if error == nil {
                submittedBusinessOwnerId = written?.id ?? existingId
            }
            return error == nil
        } catch {
            reportCaughtError(error)
            return false
        }
    }

    func submitBusinessDetails(legalName: String,
                               structure: BusinessStructure?,
                               category: BusinessCategory?,
                               ein: String,
                               email: String,
                               website: String,
                               legalAddress: FrameObjects.BillingAddress,
                               samePhysicalAddress: Bool,
                               physicalAddress: FrameObjects.BillingAddress) async -> StepResult {
        guard let accountId, !accountId.isEmpty else {
            reportUserError("Business onboarding needs an existing business account.")
            return .stay
        }
        guard let structure, let category else {
            reportUserError("Select a business type and category.")
            return .stay
        }
        guard beginAction() else { return .stay }
        defer { endAction() }

        var site = website.trimmingCharacters(in: .whitespacesAndNewlines)
        if !site.isEmpty, site.range(of: "^[a-z][a-z0-9+.-]*://", options: [.regularExpression, .caseInsensitive]) == nil {
            site = "https://\(site)"
        }
        let business = AccountRequest.UpdateBusinessAccount(
            legalBusinessName: legalName,
            businessType: structure.rawValue,
            email: email,
            website: site,
            address: legalAddress,
            ein: ein,
            mcc: category.code,
            samePhysicalAndLegalAddress: samePhysicalAddress,
            physicalAddress: samePhysicalAddress ? nil : physicalAddress
        )
        let termsOfService = FrameObjects.AccountTermsOfService(token: termsOfServiceToken, ipAddress: SiftManager.getIPAddress(), acceptedAt: formatter.string(from: Date()))
        let request = AccountRequest.UpdateAccountRequest(
            termsOfService: existingAccountHasTOS ? nil : termsOfService,
            profile: AccountRequest.UpdateAccountProfile(business: business, individual: nil)
        )
        do {
            let (_, error) = try await AccountsAPI.updateAccountWith(accountId: accountId, request: request)
            reportError(error)
            return error == nil ? .advance : .stay
        } catch {
            reportCaughtError(error)
            return .stay
        }
    }

    func loadBeneficialOwners() async {
        guard let accountId, !accountId.isEmpty else { return }
        do {
            let (owners, error) = try await BeneficialOwnersAPI.list(accountId: accountId)
            reportError(error)
            if error == nil {
                beneficialOwners = owners?.data ?? []
            }
        } catch {
            reportCaughtError(error)
        }
    }

    func inviteBeneficialOwner(firstName: String, lastName: String, email: String, role: BusinessRole) async -> Bool {
        guard let accountId, !accountId.isEmpty else {
            reportUserError("Business onboarding needs an existing business account.")
            return false
        }
        guard beginAction() else { return false }
        defer { endAction() }
        let request = BeneficialOwners.WriteRequest(
            firstName: firstName,
            lastName: lastName,
            email: email,
            roles: [role.rawValue],
            invite: true
        )
        do {
            let (_, error) = try await BeneficialOwnersAPI.create(accountId: accountId, request: request)
            reportError(error)
            if error == nil {
                await loadBeneficialOwners()
            }
            return error == nil
        } catch {
            reportCaughtError(error)
            return false
        }
    }

    func resendBeneficialOwnerInvite(ownerId: String) async {
        guard let accountId, !accountId.isEmpty else {
            reportUserError("Business onboarding needs an existing business account.")
            return
        }
        guard beginAction() else { return }
        defer { endAction() }
        do {
            let error = try await BeneficialOwnersAPI.resendInvite(accountId: accountId, ownerId: ownerId)
            reportError(error)
            if error == nil {
                await loadBeneficialOwners()
            }
        } catch {
            reportCaughtError(error)
        }
    }

    func removeBeneficialOwner(ownerId: String) async {
        guard let accountId, !accountId.isEmpty else {
            reportUserError("Business onboarding needs an existing business account.")
            return
        }
        guard beginAction() else { return }
        defer { endAction() }
        do {
            let error = try await BeneficialOwnersAPI.destroy(accountId: accountId, ownerId: ownerId)
            reportError(error)
            if error == nil {
                await loadBeneficialOwners()
            }
        } catch {
            reportCaughtError(error)
        }
    }

    func confirmBeneficialOwners() async -> StepResult {
        guard let accountId, !accountId.isEmpty else {
            reportUserError("Business onboarding needs an existing business account.")
            return .stay
        }
        guard beginAction() else { return .stay }
        defer { endAction() }
        do {
            let error = try await BeneficialOwnersAPI.confirm(accountId: accountId)
            reportError(error)
            return error == nil ? .advance : .stay
        } catch {
            reportCaughtError(error)
            return .stay
        }
    }

    private static func accountTypeArticle(_ type: FrameObjects.AccountType) -> String {
        switch type {
        case .individual: return "an individual"
        case .business: return "a business"
        }
    }

    /// Surface a networking failure as a toast. For server errors, the parsed
    /// `error_details.message` from the Frame envelope is shown when present. Onboarding API
    /// calls don't have a per-field inline error UI, so every failure routes through the toast.
    func reportError(_ error: NetworkingError?) {
        guard let error else { return }
        FrameToastCenter.shared.show(error.toastMessage())
    }

    /// Surface a user-facing failure that is not a `NetworkingError` — validation, a missing
    /// account, or a thrown error the request helpers did not wrap.
    func reportUserError(_ message: String) {
        FrameToastCenter.shared.show("Error: \(message)")
    }

    private func reportCaughtError(_ error: Error) {
        print(error)
        if let networkingError = error as? NetworkingError {
            reportError(networkingError)
        } else {
            reportUserError("Something went wrong. Please try again.")
        }
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
