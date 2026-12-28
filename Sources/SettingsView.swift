import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: PebbleModel
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var naming = false
    @State private var renaming: SavedLook?
    @State private var name = ""
    @State private var importFailed = false

    var body: some View {
        VStack(spacing: 0) {
            PreviewStrip(look: model.look, matching: model.matching)
            Form {
                notice
                looks
                shape
                style
                Section {
                    Toggle("Use Pebble cursor", isOn: $model.enabled)
                    Toggle("Match the link hand and text beam", isOn: $model.matching)
                    Toggle("Open at login", isOn: $opensAtLogin)
                        .onChange(of: opensAtLogin) { _, on in
                            try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                            opensAtLogin = SMAppService.mainApp.status == .enabled
                        }
                } footer: {
                    Text("Close this window and your cursor stays. Quit Pebble to go back to the usual one.")
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 440, height: 720)
        .alert("Save this look", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { model.save(as: name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename look", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Rename") {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if let i = model.saved.firstIndex(where: { $0.id == renaming?.id }), !trimmed.isEmpty { model.saved[i].name = trimmed }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("That picture couldn't be opened", isPresented: $importFailed) {
            Button("OK") {}
        } message: {
            Text("Try a PNG, JPEG or HEIC file.")
        }
    }

    // MARK: Sections

    @ViewBuilder private var notice: some View {
        switch model.status {
        case .blockedByPointerColor:
            Section {
                Text("macOS is using its own pointer color").font(.headline)
                Text("While that's on, macOS keeps redrawing its arrow over yours. In Display settings, scroll down to Pointer and reset the colors. Your cursor appears a few seconds later.")
                    .foregroundStyle(.secondary)
                Button("Open Display Settings") {
                    NSWorkspace.shared.open(URL(string:
                        "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?Display")!)
                }
            }
        case .needsLogout:
            Section {
                Text("Log out to finish").font(.headline)
                Text("macOS is still holding the old colored arrow. Log out, log back in, then open Pebble again.")
                    .foregroundStyle(.secondary)
            }
        case .failed:
            Section { Text("This version of macOS didn't accept the new cursor. Your usual arrow is still in use.") }
        case .on, .off:
            EmptyView()
        }
    }

    private var looks: some View {
        Section("Saved looks") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 8)], spacing: 8) {
                ForEach(model.saved) { entry in
                    Tile(title: entry.name, selected: model.look == entry.look) {
                        CursorPicture(kind: .arrow, look: entry.look.sized(18), zoom: 1.4)
                    } action: { model.look = entry.look }
                    .contextMenu {
                        Button("Rename…") { name = entry.name; renaming = entry }
                        Button("Replace with Current Look") {
                            if let i = model.saved.firstIndex(where: { $0.id == entry.id }) { model.saved[i].look = model.look }
                        }
                        Button("Delete", role: .destructive) { model.saved.removeAll { $0.id == entry.id } }
                    }
                }
            }
            HStack {
                Button("Save Current Look…") { name = ""; naming = true }
                    .disabled(model.currentSaved != nil)
                Spacer()
                if let current = model.currentSaved {
                    Button("Rename…") { name = current.name; renaming = current }
                    Button("Delete") { model.saved.removeAll { $0.id == current.id } }
                }
            }
        }
    }

    private var shape: some View {
        Section("Shape") {
            LazyVGrid(columns: Array(repeating: GridItem(spacing: 6), count: Look.Shape.allCases.count)) {
                ForEach(Look.Shape.allCases.filter { $0 != .image }, id: \.self) { shape in
                    Tile(title: shape.rawValue.capitalized, selected: model.look.shape == shape) {
                        CursorPicture(kind: .arrow, look: model.look.with(shape).sized(18), zoom: 1.2)
                    } action: { model.look.shape = shape }
                }
                Tile(title: "Image", selected: model.look.shape == .image) {
                    if model.look.image != nil {
                        CursorPicture(kind: .arrow, look: model.look.with(.image).sized(18), zoom: 1.2)
                    } else {
                        Image(systemName: "photo.badge.plus").font(.system(size: 18)).foregroundStyle(.secondary)
                    }
                } action: { model.look.image == nil ? chooseImage() : (model.look.shape = .image) }
            }
            if model.look.shape == .image, let file = model.look.image, let image = ImageStore.load(file) {
                HStack(alignment: .top, spacing: 14) {
                    ClickPointPicker(image: image, x: $model.look.clickX, y: $model.look.clickY)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Click the picture to set the exact spot that does the clicking.")
                            .foregroundStyle(.secondary)
                        Button("Choose Another Image…", action: chooseImage)
                    }
                }
            }
        }
    }

    private var style: some View {
        Section {
            Picker("Fill", selection: $model.look.fill) {
                Text("Solid").tag(Look.Fill.solid)
                Text("Gradient").tag(Look.Fill.gradient)
                Text("Glass").tag(Look.Fill.glass)
            }
            .pickerStyle(.segmented)
            ColorPicker(model.look.fill == .solid ? "Color" : "Top color", selection: color(\.color))
            if model.look.fill != .solid { ColorPicker("Bottom color", selection: color(\.color2)) }
            Toggle("Outline", isOn: $model.look.outline)
            if model.look.outline { ColorPicker("Outline color", selection: color(\.outlineColor)) }
            Toggle("Shadow", isOn: $model.look.shadow)
            Slider(value: $model.look.height, in: 12...40) { Text("Size") }
        } header: {
            Text("Style")
        } footer: {
            if model.look.shape == .image {
                Text("Your picture keeps its own colors. Fill and outline apply to the link hand and text beam.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func color(_ path: WritableKeyPath<Look, RGBA>) -> Binding<Color> {
        Binding(get: { Color(nsColor: model.look[keyPath: path].ns) },
                set: { model.look[keyPath: path] = RGBA(NSColor($0)) })
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture. One with a transparent background works best."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let file = ImageStore.add(url) else { importFailed = true; return }
        var look = model.look
        look.shape = .image; look.image = file; look.clickX = 0; look.clickY = 0
        model.look = look
    }
}

// MARK: - Pieces

private extension Look {
    func sized(_ h: Double) -> Look { var l = self; l.height = h; return l }
    func with(_ s: Shape) -> Look { var l = self; l.shape = s; return l }
}

struct CursorPicture: View {
    let kind: CursorKind, look: Look, zoom: CGFloat
    var body: some View { Image(nsImage: Artwork.image(kind, look, zoom: zoom)) }
}

/// The three cursors on a light, a dark and a coloured background.
struct PreviewStrip: View {
    let look: Look, matching: Bool

    var body: some View {
        // Enlarged so detail is visible, but never so much that a big cursor leaves the strip.
        let zoom = min(2.4, 62 / look.height)
        HStack(spacing: 0) {
            ForEach(0..<3) { i in
                ZStack {
                    [Color.white, Color(white: 0.12), Color(nsColor: look.color2.ns)][i]
                    HStack(spacing: 4) {
                        CursorPicture(kind: .arrow, look: look, zoom: zoom)
                        if matching {
                            VStack(spacing: 2) {
                                CursorPicture(kind: .hand, look: look, zoom: zoom * 0.6)
                                CursorPicture(kind: .beam, look: look, zoom: zoom * 0.6)
                            }
                        }
                    }
                }
                .clipped()
            }
        }
        .frame(height: 124)
        .accessibilityElement()
        .accessibilityLabel("Preview of your cursor")
    }
}

struct Tile<Content: View>: View {
    let title: String, selected: Bool
    @ViewBuilder let content: Content
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                content.frame(maxWidth: .infinity).frame(height: 40)
                Text(title).font(.caption).lineLimit(1).foregroundStyle(selected ? .primary : .secondary)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(selected ? 1 : 0.4)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: selected ? 2 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ClickPointPicker: View {
    let image: CGImage
    @Binding var x: Double
    @Binding var y: Double

    var body: some View {
        let k = 130 / CGFloat(max(image.width, image.height))
        let size = CGSize(width: CGFloat(image.width) * k, height: CGFloat(image.height) * k)
        Image(decorative: image, scale: 1)
            .resizable()
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .topLeading) {
                Circle().fill(.red).stroke(.white, lineWidth: 1.5)
                    .frame(width: 9, height: 9)
                    .offset(x: size.width * x - 4.5, y: size.height * y - 4.5)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                x = min(max($0.location.x / size.width, 0), 1)
                y = min(max($0.location.y / size.height, 0), 1)
            })
            .padding(6)
            .accessibilityLabel("Click point")
    }
}
