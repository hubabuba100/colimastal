import Foundation
import Testing
@testable import Colimastal

@Suite("Colimastal Core Tests")
struct ColimastalTests {
    @Test("Parse Colima NDJSON profiles")
    func parseColimaNDJSON() {
        let ndjson = """
        {"name":"default","status":"Running","arch":"aarch64","cpus":4,"memory":8589934592,"disk":64424509440,"runtime":"docker","address":"192.168.106.2"}
        {"name":"x86","status":"Stopped","arch":"x86_64","cpus":2,"memory":4294967296,"disk":32212254720,"runtime":"docker"}
        """
        let profiles = ColimaService.parseProfiles(from: ndjson)
        #expect(profiles.count == 2)
        #expect(profiles[0].name == "default")
        #expect(profiles[0].isRunning == true)
        #expect(profiles[0].memoryFormatted == "8 GB")
        #expect(profiles[1].name == "x86")
        #expect(profiles[1].isRunning == false)
    }

    @Test("HTTPChunkedDecoder decodes split chunks")
    func chunkedDecoder() {
        var decoder = HTTPChunkedDecoder()
        let part1 = Data("5\r\nHello\r\n6\r\n ".utf8)
        let part2 = Data("World\r\n0\r\n\r\n".utf8)

        let out1 = decoder.append(part1)
        let out2 = decoder.append(part2)
        let combined = String(data: out1 + out2, encoding: .utf8)

        #expect(combined == "Hello World")
        #expect(decoder.isFinished == true)
    }

    @Test("DockerLogDemuxer demuxes multiplexed stdout and stderr frames")
    func multiplexedLogDemuxer() {
        var demuxer = DockerLogDemuxer()

        let msg1 = Data("2026-11-27T18:43:05.123456789Z server started\n".utf8)
        var frame1 = Data([1, 0, 0, 0])
        var len1 = UInt32(msg1.count).bigEndian
        frame1.append(Data(bytes: &len1, count: 4))
        frame1.append(msg1)

        let msg2 = Data("warning: port busy\n".utf8)
        var frame2 = Data([2, 0, 0, 0])
        var len2 = UInt32(msg2.count).bigEndian
        frame2.append(Data(bytes: &len2, count: 4))
        frame2.append(msg2)

        let lines = demuxer.append(frame1 + frame2)
        #expect(lines.count == 2)
        #expect(lines[0].stream == .stdout)
        #expect(lines[0].timestamp == "18:43:05")
        #expect(lines[0].message == "server started")
        #expect(lines[1].stream == .stderr)
        #expect(lines[1].message == "warning: port busy")
    }

    @Test("DockerLogDemuxer handles raw TTY streams")
    func rawTTYDemuxer() {
        var demuxer = DockerLogDemuxer()
        let lines = demuxer.append(Data("line one\r\nline two\n".utf8))
        #expect(lines.count == 2)
        #expect(lines[0].stream == .stdout)
        #expect(lines[0].message == "line one")
        #expect(lines[1].message == "line two")
    }

    @Test("ContainerInfo strips leading slash and deduplicates public ports")
    func containerInfoHelpers() {
        let container = ContainerInfo(
            id: "abcdef1234567890",
            names: ["/web-app"],
            image: "nginx:latest",
            imageID: nil,
            command: nil,
            created: nil,
            state: "running",
            status: "Up 2 minutes",
            ports: [
                ContainerPort(ip: "0.0.0.0", privatePort: 80, publicPort: 8080, type: "tcp"),
                ContainerPort(ip: "::", privatePort: 80, publicPort: 8080, type: "tcp")
            ],
            labels: ["com.docker.compose.project": "my-stack"]
        )
        #expect(container.displayName == "web-app")
        #expect(container.shortID == "abcdef123456")
        #expect(container.isRunning == true)
        #expect(container.composeProject == "my-stack")
        #expect(container.publicPorts.count == 1)
        #expect(container.publicPorts[0].displayLabel == "8080:80")
    }

    @Test("ANSILogParser strips SGR codes and extracts foreground colors")
    func ansiLogParser() {
        let raw = "\u{1B}[0;36mMongoose:\u{1B}[0m errorlogs.createIndex({ user: \u{1B}[33m1\u{1B}[39m })"
        let segments = ANSILogParser.parse(raw)
        let plain = segments.map(\.text).joined()
        #expect(plain == "Mongoose: errorlogs.createIndex({ user: 1 })")
        #expect(segments.first?.text == "Mongoose:")
        #expect(segments.first?.style.foregroundColor == .systemTeal)
        #expect(segments.contains { $0.text == "1" && $0.style.foregroundColor == .systemYellow })
    }

    @Test("ComposeStack computes green, yellow, and red health states")
    func composeStackHealth() {
        let stack = ComposeStack(name: "app", status: "running(1/2)", configFiles: "")
        let runningC = ContainerInfo(
            id: "1", names: ["/a"], image: "alpine", imageID: nil, command: nil,
            created: nil, state: "running", status: "Up", ports: [],
            labels: ["com.docker.compose.project": "app"]
        )
        let stoppedC = ContainerInfo(
            id: "2", names: ["/b"], image: "alpine", imageID: nil, command: nil,
            created: nil, state: "exited", status: "Exited", ports: [],
            labels: ["com.docker.compose.project": "app"]
        )
        #expect(stack.health(matching: [runningC]) == .allRunning)
        #expect(stack.health(matching: [runningC, stoppedC]) == .partial)
        #expect(stack.health(matching: [stoppedC]) == .stopped)
    }

    @Test("TarCodec roundtrips single file preserving mode, uid, gid, and data")
    func tarCodecRoundtrip() throws {
        let payload = Data("server { listen 80; }\n".utf8)
        let archive = try TarCodec.archiveSingleFile(
            name: "nginx.conf",
            data: payload,
            mode: 0o755,
            uid: 1000,
            gid: 1000,
            mtime: 1_700_000_000
        )
        let extracted = try TarCodec.extractSingleFile(from: archive)
        #expect(extracted.name == "nginx.conf")
        #expect(extracted.data == payload)
        #expect(extracted.mode == 0o755)
        #expect(extracted.uid == 1000)
        #expect(extracted.gid == 1000)
    }

    @Test("ContainerFileService parses GNU and BusyBox ls -la output")
    func parseLSOutput() {
        let output = """
        total 48
        drwxr-xr-x 1 root root 4096 Nov 30 14:22 .
        drwxr-xr-x 1 root root 4096 Nov 30 14:22 ..
        drwxr-xr-x 2 root root 4096 Nov 29 09:10 conf.d
        -rw-r--r-- 1 root root  615 Nov 28 12:00 nginx.conf
        -rw-r--r-- 1 root root   12 2026-11-30 15:01 my file with spaces.txt
        lrwxrwxrwx 1 root root    7 Nov 27 08:00 bin -> usr/bin
        crw-rw-rw- 1 root root 1, 3 Nov 27 08:00 null
        """
        let items = ContainerFileService.parseLSOutput(output, directoryPath: "/etc")
        #expect(items.count == 5)
        #expect(items[0].name == "conf.d")
        #expect(items[0].isDirectory == true)
        #expect(items[0].path == "/etc/conf.d")

        let nginx = items.first { $0.name == "nginx.conf" }
        #expect(nginx?.isRegularFile == true)
        #expect(nginx?.size == 615)

        let spaced = items.first { $0.name == "my file with spaces.txt" }
        #expect(spaced?.path == "/etc/my file with spaces.txt")

        let link = items.first { $0.name == "bin" }
        #expect(link?.isSymlink == true)
        #expect(link?.symlinkTarget == "usr/bin")
    }

    @Test("ContainerFileService normalizes and joins paths")
    func pathHelpers() {
        #expect(ContainerFileService.normalizePath("") == "/")
        #expect(ContainerFileService.normalizePath("/etc//nginx/../nginx/conf.d/") == "/etc/nginx/conf.d")
        #expect(ContainerFileService.joinPath("/", name: "etc") == "/etc")
        #expect(ContainerFileService.joinPath("/etc", name: "nginx.conf") == "/etc/nginx.conf")
        #expect(ContainerFileService.parentDirectory(of: "/etc/nginx/nginx.conf") == "/etc/nginx")
        #expect(ContainerFileService.parentDirectory(of: "/etc") == "/")
    }

    @Test("DockerSocketClient demultiplexes exec stdout and stderr frames")
    func execDemux() {
        let outMsg = Data("hello\n".utf8)
        var frame1 = Data([1, 0, 0, 0])
        var len1 = UInt32(outMsg.count).bigEndian
        frame1.append(Data(bytes: &len1, count: 4))
        frame1.append(outMsg)

        let errMsg = Data("oops\n".utf8)
        var frame2 = Data([2, 0, 0, 0])
        var len2 = UInt32(errMsg.count).bigEndian
        frame2.append(Data(bytes: &len2, count: 4))
        frame2.append(errMsg)

        let (stdout, stderr) = DockerSocketClient.demultiplexExecOutput(frame1 + frame2)
        #expect(stdout == "hello\n")
        #expect(stderr == "oops\n")
    }

    @MainActor
    @Test("ContainerLogStore clears history and preserves clearedSince across view switches")
    func logStoreClearAndResume() {
        let store = ContainerLogStore(maxLines: 5, maxCachedContainers: 2)
        let t0 = Date(timeIntervalSince1970: 1_000)
        let initial = [
            LogLine(timestamp: "00:16:38", message: "old-1", stream: .stdout),
            LogLine(timestamp: "00:16:39", message: "old-2", stream: .stdout)
        ]

        #expect(store.resumeSince(for: "c1") == nil)
        store.append(initial, for: "c1", now: t0)
        #expect(store.lines(for: "c1").map(\.message) == ["old-1", "old-2"])
        #expect(store.resumeSince(for: "c1") == 1_000)

        let tClear = Date(timeIntervalSince1970: 1_005)
        store.clear(containerID: "c1", now: tClear)
        #expect(store.lines(for: "c1").isEmpty)
        #expect(store.clearedSince(for: "c1") == 1_005)
        #expect(store.resumeSince(for: "c1") == 1_005)

        let newLine = LogLine(timestamp: "00:16:46", message: "fresh-1", stream: .stdout)
        store.append([newLine], for: "c1", now: Date(timeIntervalSince1970: 1_006))
        #expect(store.lines(for: "c1").map(\.message) == ["fresh-1"])
    }

    @MainActor
    @Test("ContainerLogStore deduplicates overlapping lines on resume and caps at maxLines")
    func logStoreOverlapAndCap() {
        let store = ContainerLogStore(maxLines: 4, maxCachedContainers: 2)
        let lines1 = [
            LogLine(timestamp: "00:00:01", message: "a", stream: .stdout),
            LogLine(timestamp: "00:00:02", message: "b", stream: .stdout),
            LogLine(timestamp: "00:00:03", message: "c", stream: .stdout)
        ]
        store.append(lines1, for: "c1")

        // Resumed batch overlaps on "b", "c" and adds "d", "e"
        let resumed = [
            LogLine(timestamp: "00:00:02", message: "b", stream: .stdout),
            LogLine(timestamp: "00:00:03", message: "c", stream: .stdout),
            LogLine(timestamp: "00:00:03", message: "d", stream: .stdout),
            LogLine(timestamp: "00:00:04", message: "e", stream: .stdout)
        ]
        store.append(resumed, for: "c1")

        // Total would be 5 ("a","b","c","d","e"), capped to last 4 ("b","c","d","e")
        #expect(store.lines(for: "c1").map(\.message) == ["b", "c", "d", "e"])
    }
}
