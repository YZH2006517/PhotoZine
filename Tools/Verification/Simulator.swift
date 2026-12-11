import MetalKit
import UIKit
import simd

@main
final class VerificationApp: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = VerificationScene.self
        return configuration
    }
}

final class VerificationScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = VerificationController()
        window.makeKeyAndVisible()
        self.window = window
    }
}

private final class VerificationController: UIViewController, MTKViewDelegate, UIGestureRecognizerDelegate {
    private let fixture = VerificationFixture()
    private lazy var book = fixture.inspectionBook(.cloth)
    private var renderer: BookMetalRenderer?
    private var preview: MTKView?
    private var phase: Float = 0
    private var leaf = false
    private var grip = BookGrip()
    private var inspection = InspectionView.book
    private var cameraOffset: SIMD3<Float> = .zero
    private var zoom: Float = 1
    private var pinchStart: Float = 1
    private var settling: (motion: BookSettle, start: CFTimeInterval)?
    private var timer: CADisplayLink?
    private let status = UILabel()
    private let dimensions = UILabel()
    private let phaseSlider = UISlider()
    private let zoomSlider = UISlider()
    private let resetZoom = UIButton(configuration: .plain())
    private let coverMenu = UIButton(configuration: .tinted())
    private let paperMenu = UIButton(configuration: .tinted())

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        do {
            let renderer = try BookMetalRenderer(outputColorSpace: .displayP3)
            renderer.setArtwork(fixture.artwork)
            try renderer.prepareArtwork(ids: fixture.artwork.keys.sorted())
            self.renderer = renderer
            let panel = MTKView(frame: .zero, device: renderer.device)
            panel.colorPixelFormat = BookMetalRenderer.colorPixelFormat
            (panel.layer as? CAMetalLayer)?.colorspace = renderer.outputColorSpace.cgColorSpace
            panel.isPaused = true
            panel.enableSetNeedsDisplay = true
            panel.delegate = self
            panel.heightAnchor.constraint(equalTo: panel.widthAnchor, multiplier: 0.84).isActive = true
            panel.layer.cornerRadius = 14
            panel.clipsToBounds = true
            panel.accessibilityLabel = "书本三维预览"
            let flip = UIPanGestureRecognizer(target: self, action: #selector(flip(_:)))
            flip.maximumNumberOfTouches = 1
            panel.addGestureRecognizer(flip)
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
            pinch.delegate = self
            panel.addGestureRecognizer(pinch)
            let move = UIPanGestureRecognizer(target: self, action: #selector(moveCamera(_:)))
            move.minimumNumberOfTouches = 2
            move.maximumNumberOfTouches = 2
            move.delegate = self
            panel.addGestureRecognizer(move)
            preview = panel

            let binding = segments(["精装", "平摊", "小志"], label: "装帧", action: #selector(selectBinding(_:)))
            let views = segments(InspectionView.allCases.map(\.title), label: "观察位置", action: #selector(selectView(_:)))
            let turn = segments(["翻封皮", "翻纸页"], label: "翻动对象", action: #selector(selectTurn(_:)))
            phaseSlider.value = phase
            phaseSlider.accessibilityLabel = "翻页进度"
            phaseSlider.addTarget(self, action: #selector(scrub), for: .valueChanged)
            zoomSlider.minimumValue = 1
            zoomSlider.maximumValue = 5
            zoomSlider.value = zoom
            zoomSlider.accessibilityLabel = "放大倍率"
            zoomSlider.addTarget(self, action: #selector(changeZoom), for: .valueChanged)
            resetZoom.addTarget(self, action: #selector(resetCamera), for: .touchUpInside)
            resetZoom.setContentHuggingPriority(.required, for: .horizontal)
            resetZoom.accessibilityLabel = "复位镜头"
            updateZoomLabel()

            coverMenu.showsMenuAsPrimaryAction = true
            paperMenu.showsMenuAsPrimaryAction = true
            refreshMaterials()
            dimensions.textAlignment = .center
            dimensions.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            dimensions.textColor = .secondaryLabel
            dimensions.adjustsFontSizeToFitWidth = true
            updateDimensions()

            let export = UIButton(configuration: .plain())
            export.setTitle("导出验证图", for: .normal)
            export.showsMenuAsPrimaryAction = true
            export.menu = UIMenu(children: [
                UIAction(title: "书脊与书口") { [weak self] _ in self?.captureSpine() },
                UIAction(title: "材质近景") { [weak self] _ in self?.captureMaterials() },
                UIAction(title: "开合逐帧与帧时间") { [weak self] _ in self?.capture() }
            ])
            mount([panel, dimensions, views, row([zoomSlider, resetZoom]), binding,
                   row([coverMenu, paperMenu], equal: true), row([turn, phaseSlider], equal: true), export, status])
        } catch {
            status.text = String(describing: error)
            mount([status])
        }
    }

    private func segments(_ names: [String], label: String, action: Selector) -> UISegmentedControl {
        let control = UISegmentedControl(items: names)
        control.selectedSegmentIndex = 0
        control.accessibilityLabel = label
        control.addTarget(self, action: action, for: .valueChanged)
        return control
    }

    private func row(_ views: [UIView], equal: Bool = false) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.spacing = 10
        stack.alignment = .center
        stack.distribution = equal ? .fillEqually : .fill
        return stack
    }

    private func mount(_ elements: [UIView]) {
        status.numberOfLines = 0
        status.textAlignment = .center
        status.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let stack = UIStackView(arrangedSubviews: elements)
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: safe.topAnchor), scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -10)
        ])
    }

    private func refreshMaterials() {
        let covers: [(BookCoverStock, String)] = [(.linen, "染色亚麻布"), (.matteBoard, "哑光纸板")]
        let papers: [(BookPaperStock, String)] = [(.uncoated, "暖白无涂布纸"), (.satinPhoto, "微光相纸"), (.mountedMatte, "厚芯哑光纸")]
        coverMenu.setTitle(covers.first { $0.0 == book.resolvedCoverStock }?.1, for: .normal)
        coverMenu.accessibilityHint = "切换封皮材质"
        coverMenu.menu = UIMenu(title: "封皮材质", children: covers.map { stock, name in
            UIAction(title: name, state: stock == book.resolvedCoverStock ? .on : .off) { [weak self] _ in
                self?.book.coverStock = stock
                self?.materialChanged()
            }
        })
        paperMenu.setTitle(papers.first { $0.0 == book.resolvedPaperStock }?.1, for: .normal)
        paperMenu.accessibilityHint = "切换纸张材质"
        paperMenu.menu = UIMenu(title: "纸张材质", children: papers.map { stock, name in
            UIAction(title: name, state: stock == book.resolvedPaperStock ? .on : .off) { [weak self] _ in
                self?.book.paperStock = stock
                self?.materialChanged()
            }
        })
    }

    private func materialChanged() {
        refreshMaterials()
        updateDimensions()
        preview?.setNeedsDisplay()
    }

    private func updateDimensions() {
        dimensions.text = String(format: "%d 张纸  ·  书芯 %.2f mm  ·  合书 %.2f mm", book.leafCount,
                                 book.textBlockThicknessMillimeters, book.closedThicknessMillimeters)
    }

    @objc private func scrub() { stopSettling(); phase = phaseSlider.value; preview?.setNeedsDisplay() }

    @objc private func selectBinding(_ control: UISegmentedControl) {
        stopSettling()
        book = fixture.inspectionBook(BookBinding.allCases[control.selectedSegmentIndex])
        materialChanged()
    }

    @objc private func selectView(_ control: UISegmentedControl) {
        inspection = InspectionView.allCases[control.selectedSegmentIndex]
        resetCamera()
    }

    @objc private func selectTurn(_ control: UISegmentedControl) {
        stopSettling()
        leaf = control.selectedSegmentIndex == 1
        phase = 0
        phaseSlider.value = phase
        preview?.setNeedsDisplay()
    }

    @objc private func changeZoom() { setZoom(zoomSlider.value) }

    @objc private func resetCamera() {
        cameraOffset = .zero
        setZoom(1)
    }

    private func setZoom(_ scale: Float) {
        zoom = max(1, min(5, scale))
        zoomSlider.value = zoom
        updateZoomLabel()
        preview?.setNeedsDisplay()
    }

    private func updateZoomLabel() {
        let label = String(format: "%.1f×", zoom)
        resetZoom.setTitle(label, for: .normal)
        zoomSlider.accessibilityValue = label
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began { pinchStart = zoom }
        setZoom(pinchStart * Float(gesture.scale))
    }

    @objc private func moveCamera(_ gesture: UIPanGestureRecognizer) {
        guard let panel = gesture.view else { return }
        let camera = inspection.camera(for: book)
        let amount = 2 * camera.distance / zoom * tan(camera.verticalFieldOfView / 2) / Float(max(1, panel.bounds.height))
        let delta = gesture.translation(in: panel)
        let yaw = camera.azimuth, pitch = camera.elevation
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        let up = SIMD3<Float>(-sin(yaw) * sin(pitch), cos(pitch), -cos(yaw) * sin(pitch))
        cameraOffset += amount * (-Float(delta.x) * right + Float(delta.y) * up)
        gesture.setTranslation(.zero, in: panel)
        preview?.setNeedsDisplay()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        let pan = (gestureRecognizer as? UIPanGestureRecognizer) ?? (otherGestureRecognizer as? UIPanGestureRecognizer)
        return pan?.minimumNumberOfTouches == 2 && (gestureRecognizer is UIPinchGestureRecognizer || otherGestureRecognizer is UIPinchGestureRecognizer)
    }

    @objc private func flip(_ gesture: UIPanGestureRecognizer) {
        guard let panel = gesture.view else { return }
        let point = gesture.location(in: panel)
        if gesture.state == .began {
            stopSettling()
            grip = BookGrip(across: 0.95, down: Float(point.y / panel.bounds.height))
        }
        phase = unit(phase - Float(gesture.translation(in: panel).x / panel.bounds.width) * 1.8)
        phaseSlider.value = phase
        gesture.setTranslation(.zero, in: panel)
        preview?.setNeedsDisplay()
        if gesture.state == .ended || gesture.state == .cancelled {
            let speed = Float(-gesture.velocity(in: panel).x / panel.bounds.width) * 1.8
            let motion = BookSettle(progress: phase, velocity: speed, binding: book.binding)
            settling = (motion, CACurrentMediaTime())
            let timer = CADisplayLink(target: self, selector: #selector(tick(_:)))
            timer.add(to: .main, forMode: .common)
            self.timer = timer
        }
    }

    @objc private func tick(_ timer: CADisplayLink) {
        guard let settling else { stopSettling(); return }
        let elapsed = timer.timestamp - settling.start
        phase = settling.motion.progress(at: elapsed)
        phaseSlider.value = phase
        preview?.setNeedsDisplay()
        if elapsed >= settling.motion.duration { stopSettling() }
    }

    private func stopSettling() {
        timer?.invalidate()
        timer = nil
        settling = nil
    }

    private func capture() {
        let fixture = fixture
        export("BookEngine-Capture") { engine, folder in
            try VerificationCapture(fixture: fixture, renderer: engine).capture(to: folder)
        }
    }

    private func captureMaterials() {
        let fixture = fixture
        export("BookEngine-Materials") { engine, folder in
            try MaterialVerification(fixture: fixture, renderer: engine).capture(to: folder)
        }
    }

    private func captureSpine() {
        let selected = book
        export("BookEngine-Spine") { engine, folder in
            try SpineVerification(renderer: engine).capture(selected, to: folder)
        }
    }

    private func export(_ directory: String, run: @escaping (BookMetalRenderer, URL) throws -> String) {
        guard let renderer else { return }
        status.text = "正在导出验证图"
        let artwork = fixture.artwork
        DispatchQueue.global(qos: .userInitiated).async {
            let message: String
            do {
                let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let engine = try BookMetalRenderer(device: renderer.device)
                engine.setArtwork(artwork)
                message = try run(engine, base.appendingPathComponent(directory))
            } catch { message = String(describing: error) }
            DispatchQueue.main.async { self.status.text = message }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let renderer, let drawable = view.currentDrawable else { return }
        do {
            let frame = BookFrame(source: leaf ? 1 : 0, destination: leaf ? 2 : 1, progress: phase, grip: grip)
            var camera = inspection.camera(for: book)
            camera.distance /= zoom
            camera.target += cameraOffset
            try renderer.draw(book: book, frame: frame, camera: camera, to: drawable) { [weak self] result in
                if case .failure(let error) = result { DispatchQueue.main.async { self?.status.text = String(describing: error) } }
            }
        } catch { status.text = String(describing: error) }
    }
}
