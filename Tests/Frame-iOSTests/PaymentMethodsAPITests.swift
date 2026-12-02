//
//  Test.swift
//  Frame-iOS
//
//  Created by Frame Payments on 12/10/24.
//

import XCTest
@testable import Frame

final class PaymentMethodsAPITests: XCTestCase {
    let session = MockURLAsyncSession(data: nil, response: HTTPURLResponse(url: URL(string: "https://api.framepayments.com/v1/payment_methods")!,
                                                                           statusCode: 200,
                                                                           httpVersion: nil,
                                                                           headerFields: nil), error: nil)
    func testGetPaymentMethods() async {
        FrameNetworking.shared.asyncURLSession = session
        let receivedMethod = try? await PaymentMethodsAPI.getPaymentMethods().0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.getPaymentMethods().0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "1", customerId: "123456", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .active)
        let secondPaymentMethod = FrameObjects.PaymentMethod(id: "2", customerId: "654321", type: .ach, object: "", created: 0, updated: 0, livemode: true, status: .active)
        
        do {
            session.data = try JSONEncoder().encode(PaymentMethodResponses.ListPaymentMethodsResponse(meta: nil, data: [paymentMethod, secondPaymentMethod]))
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.getPaymentMethods()
            
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.data?[0].customerId, paymentMethod.customerId)
            XCTAssertEqual(thirdReceivedMethod?.data?[1].customerId, secondPaymentMethod.customerId)
            XCTAssertEqual(thirdReceivedMethod?.data?[0].id, paymentMethod.id)
            XCTAssertEqual(thirdReceivedMethod?.data?[1].id, secondPaymentMethod.id)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testGetPaymentMethod() async {
        FrameNetworking.shared.asyncURLSession = session
        let receivedMethod = try? await PaymentMethodsAPI.getPaymentMethodWith(paymentMethodId: "").0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.getPaymentMethodWith(paymentMethodId: "123").0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "1", type: .ach, object: "", created: 0, updated: 0, livemode: true, status: .active)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.getPaymentMethodWith(paymentMethodId: paymentMethod.id)
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.type, paymentMethod.type)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testGetCustomerPaymentMethods() async {
        FrameNetworking.shared.asyncURLSession = session
        let receivedMethod = try? await PaymentMethodsAPI.getPaymentMethodsWithCustomer(customerId: "", forTesting: true).0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.getPaymentMethodsWithCustomer(customerId: "123", forTesting: true).0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "1", customerId: "123456", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .active)
        let secondPaymentMethod = FrameObjects.PaymentMethod(id: "2", customerId: "654321", type: .ach, object: "", created: 0, updated: 0, livemode: true, status: .active)
        
        do {
            session.data = try JSONEncoder().encode(PaymentMethodResponses.ListPaymentMethodsResponse(meta: nil, data: [paymentMethod, secondPaymentMethod]))
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.getPaymentMethodsWithCustomer(customerId: paymentMethod.customerId ?? "", forTesting: true)
            
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.data?[0].customerId, paymentMethod.customerId)
            XCTAssertEqual(thirdReceivedMethod?.data?[1].customerId, secondPaymentMethod.customerId)
            XCTAssertEqual(thirdReceivedMethod?.data?[0].id, paymentMethod.id)
            XCTAssertEqual(thirdReceivedMethod?.data?[1].id, secondPaymentMethod.id)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testCreateCardPaymentMethod() async {
        FrameNetworking.shared.asyncURLSession = session
        let request = PaymentMethodRequest.CreateCardPaymentMethodRequest(type: .card, cardNumber: "44444444444444444", expMonth: "08", expYear: "2021", cvc: "333", customer: nil, account: nil, billing: nil)
        let receivedMethod = try? await PaymentMethodsAPI.createCardPaymentMethod(request: request).0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.createCardPaymentMethod(request: request).0
        XCTAssertNil(secondReceivedMethod)
        
        let billing = FrameObjects.BillingAddress(postalCode: "55555")
        let card = FrameObjects.PaymentCard(brand: "visa", expirationMonth: "08", expirationYear: "2021", currency: "USD", lastFourDigits: "1212")
        
        var paymentMethod = FrameObjects.PaymentMethod(id: "1", customerId: "123456", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .active)
        XCTAssertNil(paymentMethod.billing)
        XCTAssertNil(paymentMethod.card)
        
        paymentMethod.billing = billing
        paymentMethod.card = card
        
        XCTAssertNotNil(paymentMethod.billing)
        XCTAssertNotNil(paymentMethod.card)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.createCardPaymentMethod(request: request, encryptData: false)
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.card, card)
            XCTAssertEqual(thirdReceivedMethod?.billing?.postalCode, "55555")
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testCreateACHPaymentMethod() async {
        FrameNetworking.shared.asyncURLSession = session
        let request = PaymentMethodRequest.CreateACHPaymentMethodRequest(accountType: .checking, accountNumber: "1234567890123456789", routingNumber: "123456789", customer: nil, account: nil, billing: nil)
        let receivedMethod = try? await PaymentMethodsAPI.createACHPaymentMethod(request: request).0
        XCTAssertNil(receivedMethod)
        
        let billing = FrameObjects.BillingAddress(postalCode: "55555")
        let account = FrameObjects.BankAccount(accountType: .checking, accountNumber: "1234567890123456789", routingNumber: "123456789", bankName: "Chase Bank", lastFour: "6789")
        
        var paymentMethod = FrameObjects.PaymentMethod(id: "1", customerId: "123456", type: .ach, object: "", created: 0, updated: 0, livemode: true, status: .active)
        XCTAssertNil(paymentMethod.billing)
        XCTAssertNil(paymentMethod.card)
        
        paymentMethod.billing = billing
        paymentMethod.ach = account
        
        XCTAssertNotNil(paymentMethod.billing)
        XCTAssertNotNil(paymentMethod.ach)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.createACHPaymentMethod(request: request)
            XCTAssertNotNil(thirdReceivedMethod)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testUpdatePaymentMethod() async {
        FrameNetworking.shared.asyncURLSession = session
        let request = PaymentMethodRequest.UpdatePaymentMethodRequest()
        let receivedMethod = try? await PaymentMethodsAPI.updatePaymentMethodWith(paymentMethodId: "", request: request).0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.updatePaymentMethodWith(paymentMethodId: "123", request: request).0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "1", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .active)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.updatePaymentMethodWith(paymentMethodId: paymentMethod.id, request: request)
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.type, paymentMethod.type)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testAttachPaymentMethod() async {
        FrameNetworking.shared.asyncURLSession = session
        let request = PaymentMethodRequest.AttachPaymentMethodRequest(customer: "")
        let receivedMethod = try? await PaymentMethodsAPI.attachPaymentMethodWith(paymentMethodId: "", request: request).0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.attachPaymentMethodWith(paymentMethodId: "123", request: request).0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "1", customerId: "cus_123", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .active)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.attachPaymentMethodWith(paymentMethodId: paymentMethod.id, request: request)
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.type, paymentMethod.type)
            XCTAssertEqual(thirdReceivedMethod?.customerId, paymentMethod.customerId)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testDetachPaymentMethod() async {
        FrameNetworking.shared.asyncURLSession = session
        let receivedMethod = try? await PaymentMethodsAPI.detachPaymentMethodWith(paymentMethodId: "").0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.detachPaymentMethodWith(paymentMethodId: "123").0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "1", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .active)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.detachPaymentMethodWith(paymentMethodId: paymentMethod.id)
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.type, paymentMethod.type)
            XCTAssertNil(thirdReceivedMethod?.customerId)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testBlockPaymentMethodWithMethodId() async {
        FrameNetworking.shared.asyncURLSession = session
        let receivedMethod = try? await PaymentMethodsAPI.blockPaymentMethodWith(paymentMethodId: "").0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.blockPaymentMethodWith(paymentMethodId: "321").0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "321", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .blocked)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.blockPaymentMethodWith(paymentMethodId: paymentMethod.id)
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.type, paymentMethod.type)
            XCTAssertEqual(thirdReceivedMethod?.status, paymentMethod.status)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }
    
    func testUnblockPaymentMethodWithMethodId() async {
        FrameNetworking.shared.asyncURLSession = session
        let receivedMethod = try? await PaymentMethodsAPI.unblockPaymentMethodWith(paymentMethodId: "").0
        XCTAssertNil(receivedMethod)
        
        let secondReceivedMethod = try? await PaymentMethodsAPI.unblockPaymentMethodWith(paymentMethodId: "123").0
        XCTAssertNil(secondReceivedMethod)
        
        let paymentMethod = FrameObjects.PaymentMethod(id: "123", type: .card, object: "", created: 0, updated: 0, livemode: true, status: .active)
        
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (thirdReceivedMethod, _) = try await PaymentMethodsAPI.unblockPaymentMethodWith(paymentMethodId: paymentMethod.id)
            XCTAssertNotNil(thirdReceivedMethod)
            XCTAssertEqual(thirdReceivedMethod?.type, paymentMethod.type)
            XCTAssertEqual(thirdReceivedMethod?.status, paymentMethod.status)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }

    func testConnectPlaidBankAccount() async {
        FrameNetworking.shared.asyncURLSession = session

        let request = PaymentMethodRequest.ConnectPlaidBankAccountRequest(
            account: "acc_123",
            publicToken: "public-sandbox-abc123",
            accountId: "plaid-account-xyz",
            institutionName: "Chase",
            subtype: "checking"
        )

        // Verify request fields encode correctly
        XCTAssertEqual(request.account, "acc_123")
        XCTAssertEqual(request.publicToken, "public-sandbox-abc123")
        XCTAssertEqual(request.accountId, "plaid-account-xyz")
        XCTAssertEqual(request.institutionName, "Chase")
        XCTAssertEqual(request.subtype, "checking")

        // No session data → returns nil
        let nilResult = try? await PaymentMethodsAPI.connectPlaidBankAccount(request: request).0
        XCTAssertNil(nilResult)

        // Valid response data → decodes PaymentMethod
        let paymentMethod = FrameObjects.PaymentMethod(id: "pm_123", type: .ach, object: "", created: 0, updated: 0, livemode: false, status: .active)
        do {
            session.data = try JSONEncoder().encode(paymentMethod)
            let (connectedMethod, _) = try await PaymentMethodsAPI.connectPlaidBankAccount(request: request)
            XCTAssertNotNil(connectedMethod)
            XCTAssertEqual(connectedMethod?.id, paymentMethod.id)
            XCTAssertEqual(connectedMethod?.type, .ach)
        } catch {
            XCTFail("Error should not be thrown")
        }
    }

    func testConnectPlaidBankAccountNetworkError() async {
        FrameNetworking.shared.asyncURLSession = session

        let request = PaymentMethodRequest.ConnectPlaidBankAccountRequest(
            account: "acc_123",
            publicToken: "public-sandbox-abc123",
            accountId: "plaid-account-xyz",
            institutionName: nil,
            subtype: nil
        )

        // No session data → returns nil result
        let (result, _) = (try? await PaymentMethodsAPI.connectPlaidBankAccount(request: request)) ?? (nil, nil)
        XCTAssertNil(result)
    }

    func testConnectBankPaymentMethod() async {
        FrameNetworking.shared.asyncURLSession = session

        let request = PaymentMethodRequest.ConnectBankPaymentMethodRequest(account: "acc_123", connectionId: "conn_456")
        let paymentMethod = FrameObjects.PaymentMethod(
            id: "pm_123", type: .ach, object: "payment_method", created: 0, updated: 0, livemode: false,
            ach: FrameObjects.BankAccount(lastFour: "6789", bankVerificationStatus: .pending),
            status: .active, payoutEligible: false
        )
        do {
            session.data = try FrameNetworking.shared.jsonEncoder.encode(paymentMethod)
            let (connectedMethod, _) = try await PaymentMethodsAPI.connectBankPaymentMethod(request: request)
            XCTAssertEqual(connectedMethod?.id, "pm_123")
            XCTAssertEqual(connectedMethod?.ach?.bankVerificationStatus, .pending)
            XCTAssertEqual(connectedMethod?.payoutEligible, false)
            XCTAssertEqual(session.lastRequest?.url?.path, "/v1/payment_methods/connect_bank")
            XCTAssertEqual(session.lastRequest?.httpMethod, "POST")
            let body = session.lastRequest?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
            XCTAssertEqual(body?["account"], "acc_123")
            XCTAssertEqual(body?["connection_id"], "conn_456")
        } catch {
            XCTFail("Error should not be thrown")
        }
    }

    func testConnectBankPaymentMethodNetworkError() async {
        FrameNetworking.shared.asyncURLSession = session

        let request = PaymentMethodRequest.ConnectBankPaymentMethodRequest(account: "acc_123", connectionId: "conn_456")
        let (result, _) = (try? await PaymentMethodsAPI.connectBankPaymentMethod(request: request)) ?? (nil, nil)
        XCTAssertNil(result)
    }

    func testDecodesBankVerificationStatusFromAPIPayload() throws {
        let json = #"{"id":"pm_1","type":"ach","object":"payment_method","created":0,"updated":0,"livemode":false,"status":"active","payout_eligible":false,"ach":{"last_four":"6789","bank_verification_status":"not_verified"}}"#
        let paymentMethod = try FrameNetworking.shared.jsonDecoder.decode(FrameObjects.PaymentMethod.self, from: Data(json.utf8))
        XCTAssertEqual(paymentMethod.ach?.bankVerificationStatus, .notVerified)
        XCTAssertEqual(paymentMethod.payoutEligible, false)
    }

    func testDecodesDetachedPaymentMethodStatus() throws {
        let json = #"{"id":"pm_1","type":"ach","object":"payment_method","created":0,"updated":0,"livemode":false,"status":"detached"}"#
        let paymentMethod = try FrameNetworking.shared.jsonDecoder.decode(FrameObjects.PaymentMethod.self, from: Data(json.utf8))
        XCTAssertEqual(paymentMethod.status, .detached)
    }

    func testUnknownBankVerificationStatusDecodesAsNil() throws {
        let json = #"{"id":"pm_1","type":"ach","object":"payment_method","created":0,"updated":0,"livemode":false,"status":"active","ach":{"bank_verification_status":"something_new"}}"#
        let paymentMethod = try FrameNetworking.shared.jsonDecoder.decode(FrameObjects.PaymentMethod.self, from: Data(json.utf8))
        XCTAssertNil(paymentMethod.ach?.bankVerificationStatus)
    }
}
