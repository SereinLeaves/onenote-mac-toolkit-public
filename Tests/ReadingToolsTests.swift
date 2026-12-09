import Foundation

@main
struct ReadingToolsTests {
    static func main() {
        precondition(ReadingTools.restoreOCRParagraphs("第一\r\n句话。”\r再\n一行") == "第一句话。”\n再一行")
        precondition(ReadingTools.restoreOCRParagraphs("Alpha\n2 beta\n\n 下一段") == "Alpha 2 beta\n下一段")
        precondition(ReadingTools.restoreOCRParagraphs("说明\n1、条目\n续写") == "说明\n1、条目续写")
        precondition(ReadingTools.restoreOCRParagraphs("　\t \r\n") == "")
        precondition(ReadingTools.pinyinAnnotation("你好")?.hasPrefix("你好（nǐ hǎo") == true)
        precondition(ReadingTools.pinyinAnnotation("abc") == nil)
        print("OCR 段落和普通话拼音 6 项通过")
    }
}
