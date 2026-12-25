#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore
#if canImport(CoreImage)
import CoreImage.CIFilterBuiltins
#endif
#if canImport(UIKit)
import UIKit
#endif

struct QRDisplayView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    let initialEventId: String?

    @State private var events: [CheckinEventRow] = []
    @State private var selectedEventId: String = ""
    @State private var codes: EventDisplayCodes?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var keepScreenAwake = true

    private var selectedEvent: CheckinEventRow? {
        events.first { $0.id == selectedEventId } ?? events.first
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if isLoading {
                    LoadingView(message: "Loading active events…")
                        .frame(minHeight: 300)
                } else if let errorMessage {
                    BannerAlert(kind: .error, message: errorMessage)
                } else if events.isEmpty {
                    HineniCard {
                        EmptyStateView(
                            icon: "qrcode",
                            title: "No Active Events",
                            message: "No live public or scoped events are currently accepting check-ins."
                        )
                    }
                } else if let evt = selectedEvent {
                    if events.count > 1 {
                        Picker(tr("Event"), selection: $selectedEventId) {
                            ForEach(events) { e in
                                Text(tr(e.name)).tag(e.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(HineniTheme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    HineniCard(padding: 22) {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            VStack(spacing: 18) {
                                Text(tr(evt.name))
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(HineniTheme.foreground)
                                    .multilineTextAlignment(.center)

                                if let token = codes?.qrToken(at: context.date), let img = renderQRCode(from: token) {
                                    img
                                        .interpolation(.none)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 240, height: 240)
                                        .padding(14)
                                        .background(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                } else if let codes, !codes.ok || codes.qr?.isEmpty != false {
                                    Text(tr(unavailableMessage(codes)))
                                        .font(.subheadline)
                                        .foregroundStyle(HineniTheme.mutedForeground)
                                        .multilineTextAlignment(.center)
                                        .padding(.vertical, 24)
                                } else {
                                    ProgressView().tint(HineniTheme.brandPink)
                                        .frame(width: 240, height: 240)
                                }

                                if let pin = codes?.rotatingPin(at: context.date) {
                                    VStack(spacing: 6) {
                                        Text(tr("ROTATING PIN"))
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HineniTheme.mutedForeground)
                                        Text(tr(pin))
                                            .font(.system(size: 38, weight: .bold, design: .monospaced))
                                            .kerning(4)
                                            .foregroundStyle(HineniTheme.brandPink)
                                        Text(tr("Refreshes in \(codes?.pinSecondsLeft(at: context.date) ?? 15)s"))
                                            .font(.caption)
                                            .monospacedDigit()
                                            .foregroundStyle(HineniTheme.mutedForeground)
                                    }
                                    .padding(.top, 4)
                                }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    Toggle(tr("Keep Screen Awake (Kiosk Mode)"), isOn: $keepScreenAwake)
                        .padding()
                        .background(HineniTheme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(16)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .navigationTitle(tr("Venue Display"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(tr("Close")) { dismiss() }
            }
        }
        .task(id: selectedEventId) {
            await keepCodesFresh(eventId: selectedEventId)
        }
        .onChange(of: keepScreenAwake) { awake in
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = awake
            #endif
        }
        .onAppear {
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = keepScreenAwake
            #endif
        }
        .onDisappear {
            #if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
        .task {
            await loadEvents()
        }
    }

    private func loadEvents() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let list = try await SupabaseClient.shared.listActiveEvents(user: appState.currentUser)
            events = list
            let chosen = initialEventId.flatMap { id in list.first(where: { $0.id == id })?.id } ?? list.first?.id ?? ""
            selectedEventId = chosen
        } catch {
            errorMessage = error.userMessage
        }
    }

    private func keepCodesFresh(eventId: String) async {
        codes = nil
        guard !eventId.isEmpty else { return }
        while !Task.isCancelled {
            let next = try? await SupabaseClient.shared.getEventDisplayCodes(eventId: eventId)
            guard !Task.isCancelled else { return }
            // On a network failure, codes already on screen stay until they run out.
            if let next { codes = next }
            try? await Task.sleep(nanoseconds: EventDisplayCodes.refetchDelay(afterFailure: next == nil))
        }
    }

    private func unavailableMessage(_ codes: EventDisplayCodes) -> String {
        if codes.ok { return "QR check-in is not enabled for this event." }
        if codes.reason == "event_not_open" { return "Check-in isn't open for this event right now." }
        return "Only this event's admins can show its codes."
    }

    private func renderQRCode(from string: String) -> Image? {
        #if canImport(CoreImage) && canImport(UIKit)
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgimg = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return Image(uiImage: UIImage(cgImage: cgimg))
        #else
        return nil
        #endif
    }
}
#endif
