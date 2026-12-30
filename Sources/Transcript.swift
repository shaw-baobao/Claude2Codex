import Foundation

enum Transcript {
  static func textBlocks(_ message: Object) -> [String] {
    if let text = message["content"] as? String { return [text] }
    return (message["content"] as? [Object] ?? []).compactMap {
      $0["type"] as? String == "text" ? $0["text"] as? String : nil
    }
  }

  private static func messageDate(_ bytes: Data) -> Date? {
    guard !bytes.isEmpty,
      let row = try? JSONSerialization.jsonObject(with: bytes) as? Object,
      let role = row["type"] as? String, role == "assistant" || role == "user",
      row["isMeta"] as? Bool != true, row["isCompactSummary"] as? Bool != true,
      row["isApiErrorMessage"] as? Bool != true,
      let message = row["message"] as? Object, message["model"] as? String != "<synthetic>",
      let stamp = row["timestamp"] as? String,
      textBlocks(message).contains(where: { block in
        guard let text = Chat.displayText(block) else { return false }
        return ![
          "[Request interrupted by user", "<local-command-stdout>", "<local-command-stderr>",
          "<local-command-caveat>", "<task-notification>",
        ].contains(where: text.hasPrefix)
      })
    else { return nil }
    let format = Date.ISO8601FormatStyle(includingFractionalSeconds: stamp.contains("."))
    return try? format.parse(stamp)
  }

  // Read both ends of the immutable batch copy using the same rules as the preview.
  static func dates(in backup: URL) -> ClosedRange<Date>? {
    guard Bridge.sameDirectory(backup.resolvingSymlinksInPath().path, backup.path),
      let stream = fopen(backup.path, "r")
    else { return nil }
    var line: UnsafeMutablePointer<CChar>?
    var capacity = 0
    defer {
      free(line)
      fclose(stream)
    }
    var info = stat()
    guard fstat(fileno(stream), &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      let last = lastMessageDate(in: fileno(stream), length: info.st_size)
    else { return nil }
    while true {
      let size = getline(&line, &capacity, stream)
      guard size > 0, let line else { return nil }
      if let first = messageDate(Data(bytesNoCopy: line, count: size, deallocator: .none)) {
        return first <= last ? first...last : nil
      }
    }
  }

  // Claude appends bookkeeping records on exit, even to old sessions. Walk complete
  // JSONL lines backwards on the same descriptor without rereading the full history.
  static func lastMessageDate(in file: Int32, length: Int64) -> Date? {
    var offset = length
    var buffer = [UInt8](repeating: 0, count: 16 * 1024)
    var reversedLine = [UInt8]()
    while offset > 0 {
      let count = min(buffer.count, Int(offset))
      offset -= Int64(count)
      let actual = buffer.withUnsafeMutableBytes { pread(file, $0.baseAddress, count, offset) }
      guard actual == count else { return nil }
      for byte in buffer.prefix(count).reversed() {
        if byte == 0x0A {
          if let date = messageDate(Data(reversedLine.reversed())) { return date }
          reversedLine.removeAll(keepingCapacity: true)
        } else {
          reversedLine.append(byte)
        }
      }
    }
    return messageDate(Data(reversedLine.reversed()))
  }
}
