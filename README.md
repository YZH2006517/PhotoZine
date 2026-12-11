# BookEngine

独立 Swift Package，支持 iOS 17+ 和 macOS 14+。引擎以毫米为单位模拟书本，使用 Metal 实时绘制及离屏出图。`BookModel` 保留可序列化的页序、封面与印刷内容引用。旧 JSON 可继续读取，缺少材质字段时会按装帧选用亚麻布或哑光板、无涂布纸或相应装帧纸材。

## 在宿主中使用

将目录作为本地 Swift Package 引入，依赖 `BookEngine`。给 `MTKView` 或 `CAMetalLayer` 设置 `BookMetalRenderer.colorPixelFormat`。引擎默认以 sRGB 输出，可在创建 `BookMetalRenderer` 时选择 `outputColorSpace: .displayP3`。输入图片按其嵌入的色彩配置转换。实时预览应将 `CAMetalLayer.colorspace` 设为 `renderer.outputColorSpace.cgColorSpace`，离屏图像自动带有对应的色彩配置。透明的 `CGImage` 可以只提供烫印文字或页眉，剩余区域使用对应的纸张或封面材质。

```swift
import BookEngine
import MetalKit

let renderer = try BookMetalRenderer(quality: .high)
let book = BookModel(coverArtworkID: "cover", pages: [.init(artworkID: "page-1")])
renderer.setArtwork(["cover": coverCGImage, "page-1": pageCGImage])
try renderer.prepareArtwork(ids: ["cover", "page-1"])

let frame = BookFrame(source: 0, destination: 1, progress: 0.5,
                      grip: BookGrip(across: 0.95, down: 0.8))
let rendered = try renderer.image(book: book, frame: frame, width: 1536, height: 1152)
```

- 使用 `BookFrame.resting(at:)` 显示静止跨页。拖动时将手势进度直接交给 `BookFrame`。`BookGrip` 使用原纸面坐标，`down` 从书顶到书尾，`across` 从书脊到前口。正反翻页使用相邻跨页索引。为保留抓页形状，单次拖动开始后保持同一个抓点。松手时使用 `BookSettle` 从当前进度和速度求每一帧。
- 实时绘制用 `draw(book:frame:camera:to:completion:)` 提交当前 drawable。它最多保留三个在途帧，繁忙时返回 `false`，宿主可以在下一次刷新提交最新姿态。由同一个串行队列调用渲染器，GPU 完成回调在 Metal 队列执行。离屏 `image` 会等待命令结束并读回像素，宜在宿主后台队列使用。
- `BookCamera` 的位置与焦点均使用毫米。手机竖屏可以缩小绘制区域的高宽比，或增加相机到焦点的距离，以容纳展开的书。对于局部特写，直接将焦点移至书角并缩短相机距离。
- `BookGeometry` 生成前后封板、圆角倒角、独立的外书脊、内侧装订槽、环衬、左右书芯和动态双面纸。外书脊连接前后封板，内侧装订槽随书芯和活动页根变形。封皮先抬离书芯再降低支点。封板在全程保持体积，纸张在固定网格上积分成形。`Book.metal` 从同一份网格计算深度与画面，包含软投影、近桌接触变化和中缝暗部。布纹和纸纤维以材质坐标计算，并根据屏幕采样范围衰减。
- `BookScene` 和 `BookLayoutGuide` 是已有调用方的兼容入口，`BookScene` 也用于重构前的对照取样。实时 3D 入口为 `BookMetalRenderer`。PhotoZine 的旧 App 源码位于[归档目录](../Archive/PhotoZine/)。

## 材质

| 书材 | 纹理 | 基础粗糙度 | 厚度 |
| --- | --- | ---: | ---: |
| 染色亚麻布 | 0.34 × 0.27 mm 经纬间距，经纬交织和偏向性反光 | 0.64 | 随封板 |
| 哑光纸板 | 0.21 × 0.18 mm 压实纤维和细孔 | 0.87 | 随封板 |
| 暖白无涂布纸 | 0.17 × 0.49 mm 纤维，清晰纸口，较易弯曲 | 0.83 | 0.19 mm |
| 微光相纸 | 0.072 × 0.088 mm 涂层微结构，柔和反光 | 0.41 | 0.27 mm |
| 厚芯哑光纸 | 0.12 × 0.14 mm 哑光面，切口显示芯层和面纸 | 0.91 | 1.02 mm |

`BookPaperStock` 可读取 `paperWhite`、`bendCompliance` 与 `surfaceProperties`。粗糙度和尺度是引擎材质参数。材质坐标固定在纸面和封板上，封板在圆角及倒角处以展开后的毫米坐标连续采样。渲染器依据每像素覆盖的纹理尺度衰减纤维细节，并以印刷覆盖量减弱照片区域的纹理调制。用 `lighting: .grazing` 可在侧光下检查材质。

## 验证

运行 `swift test` 检查旧数据、跨页页序、布面、厚页和小志的封板投影几何、抓页弯曲、双面贴图方向及缓停求解。像素级回归测试在可以创建 Metal 设备的进程中运行。

`Tools/Verification/build-simulator.sh` 构建独立的验证 App。验证 App 默认打开 48 张纸、合书 15.65 mm 的布面精装样册。可以独立切换封皮材质和纸张，合书与书芯厚度会随纸张更新。通过「全书」「书脊」「书口」选择取景，使用 1–5 倍滑块或双指捏合放大，双指平移镜头，单指或进度条翻动。点倍率可复位镜头。“导出逐帧与帧时间”在 App 的 Documents 目录输出固定镜头的开合帧、近景、旧渲染参考图、在途反向像素比较和性能记录。「导出验证图」内的「书脊与书口」保存当前样册的合书、翻封皮 45°/90°/135°、打开、首张与中段翻页近景。材质近景输出两种灯光及正常阅读距离下的五套 Display P3 样张，并导出 60 帧默认灯光阴影序列。Metal 命令耗时与同步读回耗时分别计时，进程物理内存来自当前进程。在模拟器得到的性能属于宿主 Mac。旧渲染路径没有三维镜头，其近景来自指定区域的高分辨率裁切。
