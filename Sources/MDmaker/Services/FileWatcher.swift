import Foundation

/// 基于 FSEventStream 的工作区目录监听。
/// 文件树/当前文件的自动刷新都依赖它；流在主队列回调，内部已做防抖。
final class FileWatcher {
    /// 防抖后的事件回调（主线程派发）。可后置设置，便于所有者完成初始化后再挂接。
    var onChange: (() -> Void)?

    private var stream: FSEventStreamRef?
    private var watchedPath: String?
    private var debounceWorkItem: DispatchWorkItem?
    /// 文件系统事件密集时（git 操作、批量保存）合并为一次刷新
    private let debounceInterval: TimeInterval

    /// - Parameter debounceInterval: 事件防抖间隔
    init(debounceInterval: TimeInterval = 0.5) {
        self.debounceInterval = debounceInterval
    }

    deinit {
        stop()
    }

    /// 开始监听目录（含子目录）。重复调用会先停掉旧流。
    func start(at directoryURL: URL) {
        let path = directoryURL.path
        guard path != watchedPath else { return }
        stop()
        watchedPath = path

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf
        )
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, _, _, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
                watcher.handleEvent()
            },
            &context,
            [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.3,  // 延迟合并窗口，减少高频事件回调
            flags
        ) else {
            watchedPath = nil
            return
        }

        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        // 启动失败（路径权限异常等）时回滚状态，避免"看似在监听实则永不回调"
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            watchedPath = nil
            return
        }
    }

    /// 停止监听
    func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        watchedPath = nil
    }

    private func handleEvent() {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [onChange] in
            onChange?()
        }
        debounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + debounceInterval, execute: item)
    }
}
