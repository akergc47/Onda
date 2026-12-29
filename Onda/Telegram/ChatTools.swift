import Foundation

/// Un mensaje de texto con enlace (los que manda Onda o los que pegas tú).
struct ChatLink {
    let id: Int64
    let text: String
    /// Para saber si es repetido: la línea «🎵 Título — Artista» o, si no la tiene, el enlace.
    let key: String

    init?(message: TDObject) {
        guard let content = message.obj("content"), content.tdType == "messageText",
              let text = content.obj("text")?.str("text"), !text.isEmpty else { return nil }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        guard let url = detector?.firstMatch(in: text, range: range)?.url?.absoluteString else { return nil }
        id = message.i64("id")
        self.text = text
        if text.hasPrefix("🎵") {
            key = text.components(separatedBy: "\n")[0].lowercased()
        } else {
            key = url.hasSuffix("/") ? String(url.dropLast()) : url
        }
    }
}

extension TelegramService {
    /// Todos los mensajes de un chat que pasan ese filtro, del más nuevo al más viejo.
    func messages(in chatId: Int64, filter: String) async throws -> [TDObject] {
        _ = try? await send(["@type": "openChat", "chat_id": chatId])
        defer { Task { _ = try? await self.send(["@type": "closeChat", "chat_id": chatId]) } }
        var result: [TDObject] = []
        var from: Int64 = 0
        for _ in 0..<500 {
            let response = try await send([
                "@type": "searchChatMessages",
                "chat_id": chatId,
                "query": "",
                "from_message_id": from,
                "offset": 0,
                "limit": 100,
                "filter": ["@type": filter] as TDObject,
            ])
            let page = response["messages"] as? [TDObject] ?? []
            if page.isEmpty { break }
            result += page
            let next = response["next_from_message_id"] != nil ? response.i64("next_from_message_id") : (page.last?.i64("id") ?? 0)
            if next == 0 || next == from { break }
            from = next
        }
        return result
    }
}
