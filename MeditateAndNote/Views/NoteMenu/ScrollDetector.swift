//
//  ScrollDetector.swift
//  MeditateAndNote
//
//  Created by kwazzar on 12.08.2026.
//

import SwiftUI

// MARK: - Обёртка над UIScrollView для отслеживания состояния скролла

struct ScrollDetector<Content: View>: UIViewRepresentable {
    @Binding var isScrolling: Bool
    @Binding var isScrollingDown: Bool
    let content: Content
    
    init(isScrolling: Binding<Bool>, isScrollingDown: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self._isScrolling = isScrolling
        self._isScrollingDown = isScrollingDown
        self.content = content()
    }
    
    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.showsVerticalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        
        let hosting = UIHostingController(rootView: content)
        hosting.view.backgroundColor = .clear
        hosting.sizingOptions = .intrinsicContentSize
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(hosting.view)
        
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: scrollView.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            hosting.view.widthAnchor.constraint(equalTo: scrollView.widthAnchor)
        ])
        
        context.coordinator.hostingController = hosting
        return scrollView
    }
    
    func updateUIView(_ uiView: UIScrollView, context: Context) {
        context.coordinator.hostingController?.rootView = content
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(isScrolling: $isScrolling, isScrollingDown: $isScrollingDown)
    }
    
   final class Coordinator: NSObject, UIScrollViewDelegate {
        @Binding var isScrolling: Bool
        @Binding var isScrollingDown: Bool
        var hostingController: UIHostingController<Content>?
        private var hideTask: Task<Void, Never>?
        /// Furthest offset reached in the current direction (peak going down,
        /// trough going up). Direction flips only after the offset retreats
        /// `directionThreshold` from this extreme, so rubber-band bounce at
        /// either end cannot flicker the collapsed search state.
        private var extremeOffsetY: CGFloat = 0
        private let directionThreshold: CGFloat = 24
        
        init(isScrolling: Binding<Bool>, isScrollingDown: Binding<Bool>) {
            self._isScrolling = isScrolling
            self._isScrollingDown = isScrollingDown
        }
        
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            hideTask?.cancel()
            
            let offsetY = scrollView.contentOffset.y
            // Rubber-band overscroll past the bottom is ignored: the offset
            // there is bounce, not user intent.
            let maxOffsetY = scrollView.contentSize.height - scrollView.bounds.height
            let inOverscroll = maxOffsetY > 0 && offsetY > maxOffsetY
            if offsetY <= 0 {
                if isScrollingDown { isScrollingDown = false }
                extremeOffsetY = offsetY
            } else if !inOverscroll {
                if isScrollingDown {
                    if offsetY > extremeOffsetY {
                        extremeOffsetY = offsetY
                    } else if offsetY < extremeOffsetY - directionThreshold {
                        isScrollingDown = false
                        extremeOffsetY = offsetY
                    }
                } else {
                    if offsetY < extremeOffsetY {
                        extremeOffsetY = offsetY
                    } else if offsetY > extremeOffsetY + directionThreshold {
                        isScrollingDown = true
                        extremeOffsetY = offsetY
                    }
                }
            }
            
            if !isScrolling {
                isScrolling = true
            }
            
            hideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                self?.isScrolling = false
            }
        }
    }
}
