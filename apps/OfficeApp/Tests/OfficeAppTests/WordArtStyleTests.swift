import XCTest
@testable import OfficeApp

/// The shared WordArt model writes Word's run properties exactly as Word's gallery wrote them before the model existed.
final class WordArtStyleTests: XCTestCase {
    func testWordRunPropertiesAreWordsOwn() {
        let expected: [(String, String)] = [
            ("Fill: Black; Shadow",
             "<w:color w:val=\"000000\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:shadow w14:blurRad=\"38100\" w14:dist=\"19050\" w14:dir=\"2700000\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\"><w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:shadow>"),
            ("Fill: Blue; Shadow",
             "<w:color w:val=\"4472C4\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:shadow w14:blurRad=\"38100\" w14:dist=\"19050\" w14:dir=\"2700000\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\"><w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:shadow>"),
            ("Fill: Orange; Shadow",
             "<w:color w:val=\"ED7D31\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:shadow w14:blurRad=\"38100\" w14:dist=\"19050\" w14:dir=\"2700000\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\"><w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:shadow>"),
            ("Fill: White; Outline: Blue",
             "<w:color w:val=\"FFFFFF\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:textOutline w14:w=\"9525\" w14:cap=\"flat\" w14:cmpd=\"sng\" w14:algn=\"ctr\"><w14:solidFill><w14:srgbClr w14:val=\"4472C4\"/></w14:solidFill><w14:prstDash w14:val=\"solid\"/><w14:round/></w14:textOutline><w14:textFill><w14:solidFill><w14:srgbClr w14:val=\"FFFFFF\"/></w14:solidFill></w14:textFill>"),
            ("Outline: Black; No fill",
             "<w:color w:val=\"000000\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:textOutline w14:w=\"9525\" w14:cap=\"flat\" w14:cmpd=\"sng\" w14:algn=\"ctr\"><w14:solidFill><w14:srgbClr w14:val=\"000000\"/></w14:solidFill><w14:prstDash w14:val=\"solid\"/><w14:round/></w14:textOutline><w14:textFill><w14:noFill/></w14:textFill>"),
            ("Gradient Fill: Blue; Outline: White",
             "<w:color w:val=\"4472C4\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:textOutline w14:w=\"6350\" w14:cap=\"flat\" w14:cmpd=\"sng\" w14:algn=\"ctr\"><w14:solidFill><w14:srgbClr w14:val=\"FFFFFF\"/></w14:solidFill><w14:prstDash w14:val=\"solid\"/><w14:round/></w14:textOutline><w14:textFill><w14:gradFill><w14:gsLst><w14:gs w14:pos=\"0\"><w14:srgbClr w14:val=\"8FAADC\"/></w14:gs><w14:gs w14:pos=\"50000\"><w14:srgbClr w14:val=\"4472C4\"/></w14:gs><w14:gs w14:pos=\"100000\"><w14:srgbClr w14:val=\"203864\"/></w14:gs></w14:gsLst><w14:lin w14:ang=\"5400000\" w14:scaled=\"0\"/></w14:gradFill></w14:textFill>"),
            ("Gradient Fill: Gold; Shadow",
             "<w:color w:val=\"FFC000\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:shadow w14:blurRad=\"38100\" w14:dist=\"19050\" w14:dir=\"2700000\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\"><w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:shadow><w14:textFill><w14:gradFill><w14:gsLst><w14:gs w14:pos=\"0\"><w14:srgbClr w14:val=\"FFE699\"/></w14:gs><w14:gs w14:pos=\"50000\"><w14:srgbClr w14:val=\"FFC000\"/></w14:gs><w14:gs w14:pos=\"100000\"><w14:srgbClr w14:val=\"BF9000\"/></w14:gs></w14:gsLst><w14:lin w14:ang=\"5400000\" w14:scaled=\"0\"/></w14:gradFill></w14:textFill>"),
            ("Fill: Orange; Glow: Orange",
             "<w:color w:val=\"ED7D31\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:glow w14:rad=\"101600\"><w14:srgbClr w14:val=\"ED7D31\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:glow>"),
            ("Fill: White; Outline: Black; Glow: Gold",
             "<w:color w:val=\"FFFFFF\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:glow w14:rad=\"127000\"><w14:srgbClr w14:val=\"FFC000\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:glow><w14:textOutline w14:w=\"9525\" w14:cap=\"flat\" w14:cmpd=\"sng\" w14:algn=\"ctr\"><w14:solidFill><w14:srgbClr w14:val=\"000000\"/></w14:solidFill><w14:prstDash w14:val=\"solid\"/><w14:round/></w14:textOutline><w14:textFill><w14:solidFill><w14:srgbClr w14:val=\"FFFFFF\"/></w14:solidFill></w14:textFill>"),
            ("Fill: Blue; Reflection",
             "<w:color w:val=\"4472C4\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:reflection w14:blurRad=\"6350\" w14:stA=\"55000\" w14:stPos=\"0\" w14:endA=\"300\" w14:endPos=\"45500\" w14:dist=\"0\" w14:dir=\"5400000\" w14:fadeDir=\"5400000\" w14:sx=\"100000\" w14:sy=\"-100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"bl\"/>"),
            ("Fill: Gray; Shadow; Reflection",
             "<w:color w:val=\"7F7F7F\"/><w:sz w:val=\"72\"/><w:szCs w:val=\"72\"/><w14:shadow w14:blurRad=\"38100\" w14:dist=\"19050\" w14:dir=\"2700000\" w14:sx=\"100000\" w14:sy=\"100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"tl\"><w14:srgbClr w14:val=\"000000\"><w14:alpha w14:val=\"60000\"/></w14:srgbClr></w14:shadow><w14:reflection w14:blurRad=\"6350\" w14:stA=\"55000\" w14:stPos=\"0\" w14:endA=\"300\" w14:endPos=\"45500\" w14:dist=\"0\" w14:dir=\"5400000\" w14:fadeDir=\"5400000\" w14:sx=\"100000\" w14:sy=\"-100000\" w14:kx=\"0\" w14:ky=\"0\" w14:algn=\"bl\"/>"),
        ]
        XCTAssertEqual(WordArtStyle.all.count, expected.count)
        for (style, (name, xml)) in zip(WordArtStyle.all, expected) {
            XCTAssertEqual(style.name, name)
            XCTAssertEqual(style.wordRunProperties, xml, name)
        }
        XCTAssertEqual(TextBoxInsert.wordArtStyles.map(\.runProperties), expected.map(\.1))
        XCTAssertEqual(WordArtStyle.transforms.count, 17)
        XCTAssertEqual(WordArtStyle.transforms.first?.preset, "textNoShape")
    }
}
