import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        CreamScreen {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Even").font(Theme.display()).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { model.showSettings = true } label: {
                            Image(systemName: "gearshape").font(.title3).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Settings")
                    }
                    if model.prefs.isGrowOut {
                        Label("Grow-out mode is on: no removal steps anywhere.", systemImage: "leaf")
                            .font(.subheadline).foregroundStyle(Theme.roseText)
                    }
                    myShape
                    HomeCard(title: String(localized: "Touch-up"), detail: String(localized: "Compare with your saved shape and spot new hairs outside it."),
                             symbol: "sparkles", locked: !model.access.isPremium) {
                        model.require(.touchUp, from: .home) { openWithProfile(.touchUp) }
                    }
                    HomeCard(title: String(localized: "Grow-out"), detail: String(localized: "Fill-only guide and a dated progress diary."),
                             symbol: "leaf", locked: !model.access.isPremium) {
                        model.require(.growOutSession, from: .home) {
                            model.store.updatePreferences { $0.goalOverride = .growOut }
                            openWithProfile(.growOut)
                        }
                    }
                    HomeCard(title: String(localized: "Progress"), detail: progressDetail, symbol: "photo.on.rectangle",
                             locked: false) { model.go(.diary) }
                    HomeCard(title: String(localized: "Brow Check"), detail: String(localized: "Free symmetry check. Takes two seconds."),
                             symbol: "faceid", locked: false) { model.beginCheck() }
                    if !model.prefs.quiz.isComplete {
                        Button("Personalise my guide") { model.go(.quiz(next: .home)) }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(20)
            }
        }
    }

    private var progressDetail: String {
        let n = model.store.progress.count
        return n == 0 ? String(localized: "No progress photos yet.") : String(localized: "\(n) dated photos")
    }

    @ViewBuilder private var myShape: some View {
        if let profile = model.selectedProfile {
            Button {
                model.require(.mirror, from: .home) { model.go(.mirror) }
            } label: {
                HStack(spacing: 14) {
                    Group {
                        if let image = model.store.image(profile.current?.referenceStill) {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "bookmark").font(.largeTitle).foregroundStyle(Theme.roseText)
                        }
                    }
                    .frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: String(localized: "My shape"))
                        Text(profile.name).font(Theme.display(.title3))
                        Text(profile.source == .salon ? String(localized: "Salon shape") : String(localized: "Designed shape"))
                            .font(.caption).foregroundStyle(Theme.ink.opacity(0.6))
                        if !profile.isCompatible {
                            Text("Needs a refit after an update").font(.caption).foregroundStyle(Theme.roseText)
                        }
                    }
                    Spacer()
                    Image(systemName: model.access.isPremium ? "chevron.right" : "lock").accessibilityHidden(true)
                }
                .padding(14)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the mirror guide")
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow(text: String(localized: "My shape"))
                Text("No saved shape yet").font(Theme.display(.title3))
                Text("Scan your brows, pick a style and save it to use the mirror, touch-ups and the diary.")
                    .font(.subheadline)
                Button("Design my shape") { model.continueToMap() }.buttonStyle(PrimaryButtonStyle())
                Button("Save my salon shape") { model.require(.saveShape, from: .home) { model.go(.salonCapture) } }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        }
    }

    private func openWithProfile(_ route: Route) {
        if model.selectedProfile == nil {
            model.alert = .message(String(localized: "Save a shape first, then come back here."))
        } else {
            model.go(route)
        }
    }
}

struct HomeCard: View {
    let title: String
    let detail: String
    let symbol: String
    let locked: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Theme.roseText).frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.7))
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: locked ? "lock" : "chevron.right").foregroundStyle(Theme.ink.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .shadow(color: Theme.ink.opacity(0.04), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityValue(locked ? String(localized: "Premium") : "")
    }
}
