import SwiftUI
import PhotosUI
import VisionKit
import AVFoundation

/// Smart Scan: Capture → Read → Review → Add. Opened from the + sheet.
/// The picture never leaves the phone; only the items the person ticks and confirms are saved.
struct ScanFlowView: View {
    @Environment(DataStore.self) private var store
    @Environment(AuthStore.self) private var auth
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    /// Closes the + sheet too, when the person goes to see their schedule.
    var onFinish: () -> Void = {}
    /// During first-run setup there is no board to save to yet: the confirmed items are handed over
    /// here instead, and saved once the person is signed in.
    var collect: (([ScheduleItem]) -> Void)?

    @State private var model = ScanModel()
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var cameraBlocked = false
    @State private var cropping = false
    @State private var cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var undone = false
    @State private var undoFailed = false

    var body: some View {
        NavigationStack {
            Group {
                switch model.step {
                case .choose: chooseStep
                case .prepare, .reading: prepareStep
                case .review: ScanReviewView(model: model, collect: collect.map { hand in { items in hand(items); close() } })
                case .done: doneStep
                }
            }
            .animation(.snappy, value: model.step)
            .navigationTitle(model.step == .review ? "Review" : "Scan a schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.step != .done {
                        Button("Close", systemImage: "xmark") { close() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.saving || model.step == .reading)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                // Only the picked picture is handed over (no photo library permission is asked for).
                let data = try? await item.loadTransferable(type: Data.self)
                photoItem = nil
                if let data { model.use(fileData: data) } else { model.use(fileData: Data()) }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            DocumentCamera { image in
                showCamera = false
                if let image { model.use(cameraImage: image) }
            }
            .ignoresSafeArea()
        }
    }

    private func close() {
        model.startOver()
        dismiss()
    }

    // MARK: Choose

    private var chooseStep: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "doc.viewfinder")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.top, 24)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Turn a picture into plans").font(.title2.weight(.bold))
                    Text("Take a photo or choose a screenshot of a work rota or class timetable. DayBoard reads it on your iPhone, and you choose what to add.")
                        .font(.subheadline)
                        .foregroundStyle(Color.ink2)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: 12) {
                    if VNDocumentCameraViewController.isSupported {
                        Button { openCamera() } label: {
                            choiceLabel("Take Photo", detail: "Straightens the page for you", icon: "camera.fill")
                        }
                        .buttonStyle(PressableStyle())
                    }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        choiceLabel("Choose from Photos", detail: "A screenshot or a saved picture", icon: "photo.on.rectangle")
                    }
                    .buttonStyle(PressableStyle())
                }
                if cameraBlocked {
                    VStack(spacing: 8) {
                        Label("Camera access is off for DayBoard.", systemImage: "camera.badge.ellipsis")
                            .font(.footnote.weight(.semibold))
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(SoftButtonStyle(small: true))
                    }
                }
                messageLabel
                Label("The picture stays on your iPhone. Only the items you choose are saved.", systemImage: "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(Color.ink3)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    private func choiceLabel(_ title: String, detail: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.accent)
                .frame(width: 44, height: 44)
                .background(palette.accentSoft, in: .rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(Color.ink2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3)
        }
        .padding(14)
        .background(Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.line))
        .contentShape(.rect)
    }

    /// Asks for the camera only now, when the person wants it.
    private func openCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            cameraBlocked = true
            Haptics.warning()
        default:
            cameraBlocked = false
            showCamera = true
        }
    }

    @ViewBuilder private var messageLabel: some View {
        if let message = model.message {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.orange.opacity(0.1), in: .rect(cornerRadius: 12))
        }
    }

    // MARK: Prepare and read

    private var prepareStep: some View {
        VStack(spacing: 14) {
            if let image = model.image {
                ZStack {
                    CropCanvas(image: image, cropping: cropping, rect: $cropRect)
                        .opacity(model.step == .reading ? 0.35 : 1)
                    if model.step == .reading { readingOverlay }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 20)
            }
            messageLabel.padding(.horizontal, 20)
            if model.step == .prepare { prepareControls }
        }
        .padding(.top, 8)
        .safeAreaInset(edge: .bottom) {
            if model.step == .prepare {
                Button {
                    if cropping { applyCrop() }
                    model.read(store: store)
                } label: {
                    Label("Find schedule", systemImage: "text.viewfinder")
                }
                .buttonStyle(PrimaryButtonStyle(tint: palette.accent, foreground: palette.onAccent))
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
    }

    private var prepareControls: some View {
        // Full labels when they fit (large text sizes fall back to icons, each still named for VoiceOver).
        ViewThatFits(in: .horizontal) {
            controlRow(iconsOnly: false)
            controlRow(iconsOnly: true)
        }
        .padding(.horizontal, 20)
    }

    private func controlRow(iconsOnly: Bool) -> some View {
        HStack(spacing: 10) {
            if cropping {
                Button("Cancel") { cropping = false; cropRect = .init(x: 0, y: 0, width: 1, height: 1) }
                    .buttonStyle(SoftButtonStyle(small: true))
                Button("Apply crop", systemImage: "checkmark") { applyCrop() }
                    .buttonStyle(AccentButtonStyle(small: true))
            } else {
                Group {
                    Button("Crop", systemImage: "crop") { cropping = true; Haptics.select() }
                    Button("Rotate", systemImage: "rotate.right") { model.rotate(); Haptics.select() }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Replace", systemImage: "photo")
                    }
                }
                .labelStyle(iconsOnly ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
                .buttonStyle(SoftButtonStyle(small: true))
                Button("Remove", systemImage: "trash") { model.startOver() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(SoftButtonStyle(small: true))
                    .accessibilityLabel("Remove picture")
            }
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func applyCrop() {
        model.crop(to: cropRect)
        cropRect = .init(x: 0, y: 0, width: 1, height: 1)
        cropping = false
        Haptics.select()
    }

    private var readingOverlay: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Reading your schedule…").font(.headline)
            if model.firstRun {
                Text("The first scan can take a little longer.")
                    .font(.footnote).foregroundStyle(Color.ink2)
            }
            Button("Cancel") { model.cancelReading() }
                .buttonStyle(SoftButtonStyle(small: true))
        }
        .padding(24)
        .background(.regularMaterial, in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    // MARK: Done

    private var doneTitle: String {
        let added = model.imported.savedCount, updated = model.imported.updated.count
        let addText = "Added \(added) item\(added == 1 ? "" : "s")"
        let updateText = "updated \(updated) item\(updated == 1 ? "" : "s")"
        switch (added, updated) {
        case (_, 0): return addText + " to your schedule"
        case (0, _): return "Updated \(updated) item\(updated == 1 ? "" : "s")"
        default: return "\(addText) and \(updateText)"
        }
    }

    private var doneStep: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: undone ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(undone ? Color.ink2 : palette.accent)
                .symbolEffect(.bounce, value: undone)
            Text(undone ? "Import undone" : doneTitle)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text(undone ? "The items from this scan were removed and any updates were put back. Nothing else changed."
                        : auth.userID == nil ? "Saved on this phone." : "Saved to your account, so they show up everywhere you use DayBoard.")
                .font(.subheadline).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
            if undoFailed {
                Label("Some items couldn't be removed. Check your connection and try again.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Spacer()
            VStack(spacing: 10) {
                if !undone {
                    Button {
                        router.showAdd = false
                        router.tab = .calendar
                        dismiss()
                        onFinish()
                    } label: { Text("View schedule") }
                    .buttonStyle(PrimaryButtonStyle(tint: palette.accent, foreground: palette.onAccent))
                    Button {
                        Task {
                            let ok = await model.undoImport(store: store)
                            undoFailed = !ok
                            if ok { undone = true; Haptics.success() } else { Haptics.warning() }
                        }
                    } label: { Label("Undo import", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity) }
                    .buttonStyle(SoftButtonStyle())
                }
                Button { dismiss() } label: { Text("Done").frame(maxWidth: .infinity) }
                    .buttonStyle(SoftButtonStyle())
            }
        }
        .padding(24)
    }
}

// MARK: - Picture with crop handles

/// The picture fitted to the space, with a crop frame the person drags by its corners.
private struct CropCanvas: View {
    let image: CGImage
    let cropping: Bool
    @Binding var rect: CGRect

    var body: some View {
        GeometryReader { geo in
            let size = fitted(in: geo.size)
            let origin = CGPoint(x: (geo.size.width - size.width) / 2, y: (geo.size.height - size.height) / 2)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: size.width, height: size.height)
                    .clipShape(.rect(cornerRadius: 12))
                    .offset(x: origin.x, y: origin.y)
                    .accessibilityLabel("The picture to scan")
                if cropping {
                    let frame = CGRect(x: origin.x + rect.minX * size.width, y: origin.y + rect.minY * size.height,
                                       width: rect.width * size.width, height: rect.height * size.height)
                    Rectangle()
                        .strokeBorder(.white, lineWidth: 2)
                        .background(Color.white.opacity(0.08))
                        .shadow(radius: 2)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .allowsHitTesting(false)
                    ForEach(0..<4, id: \.self) { corner in
                        handle(corner, frame: frame, size: size, origin: origin)
                    }
                }
            }
        }
    }

    private func fitted(in space: CGSize) -> CGSize {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let scale = min(space.width / w, space.height / h)
        return CGSize(width: w * scale, height: h * scale)
    }

    private func handle(_ corner: Int, frame: CGRect, size: CGSize, origin: CGPoint) -> some View {
        let isRight = corner == 1 || corner == 2, isBottom = corner >= 2
        let point = CGPoint(x: isRight ? frame.maxX : frame.minX, y: isBottom ? frame.maxY : frame.minY)
        return Circle()
            .fill(.white)
            .frame(width: 26, height: 26)
            .shadow(radius: 2)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .offset(x: point.x - 22, y: point.y - 22)
            .gesture(DragGesture().onChanged { value in
                let x = min(max((value.location.x - origin.x) / size.width, 0), 1)
                let y = min(max((value.location.y - origin.y) / size.height, 0), 1)
                var r = rect
                let minSide: CGFloat = 0.1
                if isRight { r.size.width = max(minSide, x - r.minX) } else { let maxX = r.maxX; r.origin.x = min(x, maxX - minSide); r.size.width = maxX - r.origin.x }
                if isBottom { r.size.height = max(minSide, y - r.minY) } else { let maxY = r.maxY; r.origin.y = min(y, maxY - minSide); r.size.height = maxY - r.origin.y }
                rect = r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            })
            .accessibilityLabel(["Top left", "Top right", "Bottom right", "Bottom left"][corner] + " crop corner")
    }
}

// MARK: - Camera

/// VisionKit's document camera: finds the page edges and straightens the page. Only the first page is used.
private struct DocumentCamera: UIViewControllerRepresentable {
    let done: (CGImage?) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (CGImage?) -> Void
        init(done: @escaping (CGImage?) -> Void) { self.done = done }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done(scan.pageCount > 0 ? scan.imageOfPage(at: 0).cgImage : nil)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done(nil) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { done(nil) }
    }
}

/// Lets one modifier switch between label styles.
private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(Label($0).labelStyle(style)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
