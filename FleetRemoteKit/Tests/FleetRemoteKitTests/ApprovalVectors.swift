import Foundation

@testable import FleetRemoteKit

/// Requests as fleet's module writes them, made with its own code (branch
/// feat/phone-approval, pam_fleet_approve.m of 28 December 2026), and the hash
/// that its test harness puts in the message to sign.
enum ApprovalVectors {
    struct Vector: Sendable {
        let request: String
        let hash: String
        var bytes: Data { Data((request + "\n").utf8) }
    }

    static let id = "0123456789abcdef0123456789abcdef"

    static let plain = Vector(
        request: #"{"v":1,"id":"0123456789abcdef0123456789abcdef","nonce":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","created":1000,"expires":1060,"host":"example-mac","user":"dev","uid":501,"service":"sudo","tty":"/dev/ttys003","cwd":"/srv/project","argv":["sudo","/usr/bin/true"],"env":{"PATH":"/opt/homebrew/bin:/usr/bin:/bin"},"pane":"%3","parent":"bash"}"#,
        hash: "5d04f6edf9229ccb4e007acc75f2cda09cc281eaacd6eaaa1c8987e83264c0f2")
    static let noVariables = Vector(
        request: #"{"v":1,"id":"0123456789abcdef0123456789abcdef","nonce":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","created":1000,"expires":1060,"host":"example-mac","user":"dev","uid":501,"service":"sudo","tty":"","cwd":"/","argv":["sudo","-v"],"env":{},"pane":"","parent":"bash"}"#,
        hash: "bb3c757416e58fdcc48dea4bc8d20e4079f66571d8d211f85034249de1bd876e")
    static let hidden = Vector(
        request: #"{"v":1,"id":"0123456789abcdef0123456789abcdef","nonce":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","created":1000,"expires":1060,"host":"example-mac","user":"dev","uid":501,"service":"sudo","tty":"","cwd":"/srv/café 日本","argv":["sudo","-HE","rm","a b","two\u000alines","x\u202ey\u200b","q\"\\","","bad�byte","tag\udb40\udc41"],"env":{"HOME":"/tmp/other","EDITOR":"vim -u NONE","PATH":"/usr/bin:/bin"},"pane":"","parent":"bash"}"#,
        hash: "dfd362da5b21583e9858207b5fb0367a732d8ce207b8dae81a4656905f8908c6")
    static let truncated = Vector(
        request: #"{"v":1,"id":"0123456789abcdef0123456789abcdef","nonce":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","created":1000,"expires":1060,"host":"example-mac","user":"dev","uid":501,"service":"sudo","tty":"","cwd":"/srv/project","argv":["sudo","echo","1","2","3","4","5","6","7","8","9","10","11","12","13","14","15","16","17","18","19","20","21","22","23","24","25","26","27","28","29","30","31","32","33","34","35","36","37","38","39","40","41","42","43","44","45","46","47","48","49","50","51","52","53","54","55","56","57","58","59","60","61","62"],"env":{"PATH":"/usr/bin"},"truncated":true,"pane":"","parent":"bash"}"#,
        hash: "4ba78f60152d1701dee9a50743249494a3075c099a5ca7ad63784195c5db1c3e")
    /// From the module that names the process too (29 December 2026).
    static let withProcess = Vector(
        request: #"{"v":1,"id":"0123456789abcdef0123456789abcdef","nonce":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","created":100,"expires":160,"host":"example-mac","user":"tester","uid":501,"pid":94918,"service":"sudo","tty":"","cwd":"/usr/share","argv":["sudo","request","/usr/bin/true"],"env":{"PATH":"/usr/bin:/bin"},"pane":"%3","parent":"bash"}"#,
        hash: "87d2402d88af308ded6467dc6ccffdb32794439da0d9865e8ff5d74071e337ba")
}
