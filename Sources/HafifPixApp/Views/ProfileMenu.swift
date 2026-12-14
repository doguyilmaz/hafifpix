import SwiftUI
import HafifPixCore

struct ProfileMenu: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var saving = false
    @State private var deleting: SavedProfile?

    private var duplicate: Bool {
        model.profiles.contains { $0.named(name) } || OptimizationSettings.Profile.allCases.contains {
            $0.title.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        }
    }

    var body: some View {
        Menu {
            ForEach(OptimizationSettings.Profile.allCases, id: \.self) { profile in
                Button(profile.title) {
                    model.selectedProfile = nil
                    model.settings.apply(profile)
                }
            }
            if !model.profiles.isEmpty {
                Divider()
                ForEach(model.profiles) { profile in
                    Button(profile.name) {
                        if let value = profile.applying(to: model.settings) {
                            model.settings = value
                            model.selectedProfile = profile.name
                        }
                    }
                }
            }
            Divider()
            Button(L("Save Profile…")) { name = ""; saving = true }
            if !model.profiles.isEmpty {
                Menu(L("Delete Profile…")) {
                    ForEach(model.profiles) { profile in
                        Button(profile.name) { deleting = profile }
                    }
                }
            }
        } label: {
            Text(model.activeProfileTitle).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: 125, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .help(L("Profile") + " · " + model.activeProfileTitle)
        .sheet(isPresented: $saving) {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("Save Profile")).font(.headline)
                TextField(L("Profile name"), text: $name)
                    .onChange(of: name) { if name.count > 64 { name = String(name.prefix(64)) } }
                ZStack(alignment: .topLeading) {
                    Text(L("Profiles always save copies and keep your current destination."))
                        .foregroundStyle(.secondary)
                        .opacity(duplicate ? 0 : 1)
                        .accessibilityHidden(duplicate)
                    if duplicate {
                        Text(L("A profile with this name already exists.")).modifier(ResultTint(color: .orange))
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(L("Cancel")) { saving = false }.keyboardShortcut(.cancelAction)
                    Button(L("Save")) {
                        guard let profile = SavedProfile(name: name, settings: model.settings), !duplicate else { return }
                        model.profiles.append(profile)
                        model.selectedProfile = profile.name
                        saving = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(duplicate || SavedProfile(name: name, settings: model.settings) == nil)
                }
            }
            .padding(20).frame(width: 350)
        }
        .alert(L("Delete Profile"), isPresented: Binding(get: { deleting != nil },
               set: { if !$0 { deleting = nil } }), presenting: deleting) { profile in
            Button(L("Delete"), role: .destructive) {
                model.profiles.removeAll { $0.id == profile.id }
                if model.selectedProfile == profile.name { model.selectedProfile = nil }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: { profile in Text(profile.name) }
    }
}
