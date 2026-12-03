import SwiftUI

/// Shown once, the first time someone opens the app, so they can create their profile.
/// Later changes go through the profile button on the Home screen.
struct WelcomeView: View {
    @ObservedObject var vm: AppViewModel
    let onFinish: () -> Void
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "person.crop.circle.badge.plus")
                .font(.system(size: 80))
                .foregroundStyle(Color.goalsLime)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text("Welcome to ProductiviMe")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Let's set up your profile. What should we call you?")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("Your name", text: $name)
                .textContentType(.givenName)
                .submitLabel(.done)
                .focused($nameFocused)
                .onSubmit(finish)
                .font(.title3)
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.goalsLime, lineWidth: 2)
                )
            Text("You can change this anytime in Settings, from the gear button on the Home screen.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button(action: finish) {
                Text("Get Started")
                    .font(.headline)
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        Capsule().fill(Color.goalsLime.opacity(trimmedName.isEmpty ? 0.4 : 1))
                    )
            }
            .disabled(trimmedName.isEmpty)
        }
        .padding(24)
        .background(Color(.systemBackground).ignoresSafeArea())
        .onAppear { nameFocused = true }
    }

    private func finish() {
        guard !trimmedName.isEmpty else { return }
        vm.setUsername(trimmedName)
        onFinish()
    }
}
