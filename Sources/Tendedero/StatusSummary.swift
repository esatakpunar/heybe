import Foundation

struct StatusSummary: Equatable {
    let images: Int
    let texts: Int
    let links: Int
    var count: Int { images + texts + links }
    var description: String {
        count == 0 ? L("The history is empty") : String(format: L("%d images · %d texts · %d links in the history"), images, texts, links)
    }
    @MainActor init(line: Line) {
        images = line.liveCount
        texts = line.texts.entries.count
        links = line.links.entries.count
    }
    init(images: Int, texts: Int, links: Int) { self.images = max(0, images); self.texts = max(0, texts); self.links = max(0, links) }
}
