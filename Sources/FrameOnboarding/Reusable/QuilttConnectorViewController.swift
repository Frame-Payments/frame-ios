//
//  QuilttConnectorViewController.swift
//  FrameOnboarding
//

import UIKit
import WebKit

/// Presents the Quiltt Connector web view full screen, the way Plaid Link presents its own UI.
final class QuilttConnectorViewController: UIViewController {
    private let connectorWebView: WKWebView

    init(connectorWebView: WKWebView) {
        self.connectorWebView = connectorWebView
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        connectorWebView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(connectorWebView)
        NSLayoutConstraint.activate([
            connectorWebView.topAnchor.constraint(equalTo: view.topAnchor),
            connectorWebView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            connectorWebView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            connectorWebView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }
}
