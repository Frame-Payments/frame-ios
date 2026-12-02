//
//  FrameEndpoints.swift
//  Frame-iOS
//
//  Created by Frame Payments on 9/26/24.
//

import Foundation

enum PaymentMethodEndpoints: FrameNetworkingEndpoints {
    //MARK: Payment Method Endpoints
    case getPaymentMethods(perPage: Int?, page : Int?)
    case getPaymentMethodWith(paymentMethodId: String)
    case getPaymentMethodsWithCustomer(customerId: String)
    case getPaymentMethodsWithAccount(accountId: String)
    case createPaymentMethod
    case updatePaymentMethodWith(paymentMethodId: String)
    case attachPaymentMethodWith(paymentMethodId: String)
    case detachPaymentMethodWith(paymentMethodId: String)
    case blockPaymentMethodWith(paymentMethodId: String)
    case unblockPaymentMethodWith(paymentMethodId: String)
    case connectPlaidBankAccount
    case connectBankPaymentMethod
    
    var endpointURL: String {
        switch self {
        case .getPaymentMethods, .createPaymentMethod:
            return "/v1/payment_methods"
        case .connectPlaidBankAccount:
            return "/v1/payment_methods/connect_plaid"
        case .connectBankPaymentMethod:
            return "/v1/payment_methods/connect_bank"
        case .getPaymentMethodWith(let paymentMethodId), .updatePaymentMethodWith(let paymentMethodId):
            return "/v1/payment_methods/\(paymentMethodId)"
        case .getPaymentMethodsWithCustomer(let customerId):
            return "/v1/customers/\(customerId)/payment_methods"
        case .getPaymentMethodsWithAccount(let accountId):
            return  "/v1/accounts/\(accountId)/payment_methods"
        case .attachPaymentMethodWith(let paymentMethodId):
            return "/v1/payment_methods/\(paymentMethodId)/attach"
        case .detachPaymentMethodWith(let paymentMethodId):
            return "/v1/payment_methods/\(paymentMethodId)/detach"
        case .blockPaymentMethodWith(let paymentMethodId):
            return "/v1/payment_methods/\(paymentMethodId)/block"
        case .unblockPaymentMethodWith(let paymentMethodId):
            return "/v1/payment_methods/\(paymentMethodId)/unblock"
        }
    }
    
    var httpMethod: HTTPMethod {
        switch self {
        case .createPaymentMethod, .attachPaymentMethodWith, .detachPaymentMethodWith, .blockPaymentMethodWith, .unblockPaymentMethodWith, .connectPlaidBankAccount, .connectBankPaymentMethod:
            return .POST
        case .updatePaymentMethodWith:
            return .PATCH
        default:
            return .GET
        }
    }
    
    var queryItems: [URLQueryItem]? {
        switch self {
        case .getPaymentMethods(let perPage, let page):
            var queryItems: [URLQueryItem] = []
            if let perPage { queryItems.append(URLQueryItem(name: "per_page", value: "\(perPage)")) }
            if let page { queryItems.append(URLQueryItem(name: "page", value: "\(page)")) }
            return queryItems
        default:
            return nil
        }
    }
}
