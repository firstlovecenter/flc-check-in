#if canImport(SwiftUI)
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
    @State private var secretHex: String?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var keepScreenAwake = true

    private var selectedEvent: CheckinEventRow? {
        events.first { $0.id == selectedEventId } ?? events.first
    }

    private func qrToken(at now: Date) -> String? {
        guard let evt = selectedEvent, let secretHex else { return nil }
        let bucket = CheckinsCrypto.currentBucket(timestampMs: now.timeIntervalSince1970 * 1000.0, windowSec: 60)
        return CheckinsCrypto.generateQrToken(secretHex: secretHex, eventId: evt.id, bucket: bucket)
    }

    private func rotatingPin(at now: Date) -> String? {
        guard let evt = selectedEvent, let secretHex else { return nil }
        let bucket = CheckinsCrypto.currentBucket(timestampMs: now.timeIntervalSince1970 * 1000.0, windowSec: 15)
        return CheckinsCrypto.generateRotatingPin(secretHex: secretHex, eventId: evt.id, bucket: bucket)
    }

    private func pinSecondsRemaining(at now: Date) -> Int {
        let sec = Int(now.timeIntervalSince1970) % 15
        return 15 - sec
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
                        Picker("Event", selection: $selectedEventId) {
                            ForEach(events) { e in
                                Text(e.name).tag(e.id)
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
                                Text(evt.name)
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(HineniTheme.foreground)
                                    .multilineTextAlignment(.center)

                                if let token = qrToken(at: context.date), let img = renderQRCode(from: token) {
                                    img
                                        .interpolation(.none)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 240, height: 240)
                                        .padding(14)
                                        .background(.white)
                                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                } else {
                                    ProgressView().tint(HineniTheme.brandPink)
                                        .frame(width: 240, height: 240)
                                }

                                if let pin = rotatingPin(at: context.date) {
                                    VStack(spacing: 6) {
                                        Text("ROTATING PIN")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(HineniTheme.mutedForeground)
                                        Text(pin)
                                            .font(.system(size: 38, weight: .bold, design: .monospaced))
                                            .kerning(4)
                                            .foregroundStyle(HineniTheme.brandPink)
                                        Text("Refreshes in \(pinSecondsRemaining(at: context.date))s")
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

                    Toggle("Keep Screen Awake (Kiosk Mode)", isOn: $keepScreenAwake)
                        .padding()
                        .background(HineniTheme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(16)
        }
        .background(HineniTheme.background.ignoresSafeArea())
        .navigationTitle("Venue Display")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .onChange(of: selectedEventId) { newId in
            Task { await fetchSecret(eventId: newId) }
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
            if !chosen.isEmpty {
                await fetchSecret(eventId: chosen)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func fetchSecret(eventId: String) async {
        guard !eventId.isEmpty else { return }
        secretHex = try? await SupabaseClient.shared.getEventDisplaySecret(eventId: eventId)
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
