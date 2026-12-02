//
//  File.swift
//  Frame-iOS
//
//  Created by Frame Payments on 1/14/26.
//

import Foundation

enum AccountEndpoints: FrameNetworkingEndpoints {
    //MARK: Account Endpoints
    case createAccount
    case updateAccount(accountId: String)
    case getAccounts(status: FrameObjects.AccountStatus?, type: FrameObjects.AccountType? , externalId: String?, includeDisabled: Bool = false)
    case getAccountWith(accountId: String)
    case deleteAccountWith(accountId: String)
    case searchAccounts(email: String)
    case getAccountPaymentMethods(accountId: String)
    case restrictAccount(accountId: String)
    case unrestrictAccount(accountId: String)
    case getPlaidLinkToken(accountId: String)
    case getBankLinkSession(accountId: String, paymentMethodId: String?)
    case electPayoutMethod(accountId: String)

    var endpointURL: String {
        switch self {
        case .createAccount, .getAccounts:
            return "/v1/accounts"
        case .updateAccount(let accountId), .getAccountWith(let accountId), .deleteAccountWith(let accountId):
            return "/v1/accounts/\(accountId)"
        case .searchAccounts:
            return "/v1/accounts/search"
        case .getAccountPaymentMethods(let accountId):
            return "/v1/accounts/\(accountId)/payment_methods"
        case .restrictAccount(let accountId):
            return "/v1/accounts/\(accountId)/restrict"
        case .unrestrictAccount(let accountId):
            return "/v1/accounts/\(accountId)/unrestrict"
        case .getPlaidLinkToken(let accountId):
            return "/v1/accounts/\(accountId)/plaid_link_token"
        case .getBankLinkSession(let accountId, _):
            return "/v1/accounts/\(accountId)/bank_link_session"
        case .electPayoutMethod(let accountId):
            return "/v1/accounts/\(accountId)/elect_payout_method"
        }
    }

    var httpMethod: HTTPMethod {
        switch self {
        case .createAccount, .restrictAccount, .unrestrictAccount, .electPayoutMethod:
            return .POST
        case .updateAccount:
            return .PATCH
        case .deleteAccountWith:
            return .DELETE
        default:
            return .GET
        }
    }

    var queryItems: [URLQueryItem]? {
        switch self {
        case .getAccounts(let status, let type, let externalId, let includeDisabled):
            var queryItems: [URLQueryItem] = []
            if let status { queryItems.append(URLQueryItem(name: "status", value: status.rawValue)) }
            if let type { queryItems.append(URLQueryItem(name: "type", value: type.rawValue)) }
            if let externalId { queryItems.append(URLQueryItem(name: "external_id", value: externalId)) }
            queryItems.append(URLQueryItem(name: "include_disabled", value: includeDisabled.description))
            return queryItems
        case .searchAccounts(let email):
            return [URLQueryItem(name: "email", value: email)]
        case .getBankLinkSession(_, let paymentMethodId):
            return paymentMethodId.map { [URLQueryItem(name: "payment_method", value: $0)] }
        default:
            return nil
        }
    }
}
