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
}
