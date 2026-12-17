import SwiftUI
import UIKit

extension View {
    /// UIKit turns off the swipe from the left edge when the navigation bar is hidden.
    /// This turns it back on for screens that draw their own Back button.
    func allowsSwipeBack() -> some View {
        background(SwipeBackEnabler().accessibilityHidden(true))
    }
}

private struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let gesture = navigationController?.interactivePopGestureRecognizer else { return }
            gesture.delegate = self
            gesture.isEnabled = true
        }

        /// Never on the first screen: a swipe there would freeze the navigation stack.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
