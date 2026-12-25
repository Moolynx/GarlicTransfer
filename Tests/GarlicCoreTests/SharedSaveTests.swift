import XCTest
@testable import GarlicCore

final class SharedSaveTests:XCTestCase {
    private var folder=URL(fileURLWithPath:"/")
    override func setUpWithError()throws {
        folder=FileManager.default.temporaryDirectory.appendingPathComponent("shared-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    }
    override func tearDown() {try? FileManager.default.removeItem(at:folder)}
    private func sfo(game:String="PPSA14251",slot:String,about:String="",owner:[UInt8]=Array(repeating:0,count:8))->Data {
        func le(_ value:Int,_ width:Int)->[UInt8] {(0..<width).map {(byte:Int)->UInt8 in UInt8((value>>(8*byte)) & 255)}}
        let fields:[(String,Int,[UInt8])]=[("ACCOUNT_ID",4,owner),("MAINTITLE",0x0204,Array("Saved Data".utf8)+[0]),("SAVEDATA_DIRECTORY",0x0204,Array(slot.utf8)+[0]),
                                           ("SUBTITLE",0x0204,Array(about.utf8)+[0]),("TITLE_ID",0x0204,Array(game.utf8)+[0])]
        var keys:[UInt8]=[],values:[UInt8]=[],index:[UInt8]=[]
        for (key,format,bytes) in fields {
            for (value,width) in [(keys.count,2),(format,2),(bytes.count,4),(bytes.count,4),(values.count,4)] {index+=le(value,width)}
            keys+=Array(key.utf8)+[0];values+=bytes
        }
        while keys.count%4 != 0 {keys.append(0)}
        let start=20+index.count
        var header:[UInt8]=[0,80,83,70]
        for value in [0x101,start,start+keys.count,fields.count] {header+=le(value,4)}
        return Data(header+index+keys+values)
    }
    private func archive(_ files:[(String,Data)])throws->URL {
        let url=folder.appendingPathComponent(UUID().uuidString+".zip")
        return try MadeUp.zip(files,at:url)
    }
    private func slot(_ root:String,_ name:String,data:Int=10,about:String="",game:String="PPSA14251")->[(String,Data)] {
        [(root+"game.sav",Data(count:data)),(root+"sce_sys/keystone",Data(count:96)),(root+"sce_sys/param.sfo",sfo(game:game,slot:name,about:about))]
    }
    private func unpack(_ files:[(String,Data)],game:String="PPSA14251")throws->[SharedSlot] {
        try SharedSaves.unpack(archive(files),game:game,to:folder.appendingPathComponent(UUID().uuidString,isDirectory:true))
    }
    func testFindsEachFolderAndItsSlot()throws {
        let slots=try unpack(slot("dec/PPSA14251/sdimg_UserSettings/","UserSettings",data:20)+slot("dec/PPSA14251/sdimg_StoryProgression/","StoryProgression",data:900)+[("__MACOSX/._x",Data(count:4)),("dec/.DS_Store",Data(count:4))])
        XCTAssertEqual(slots.map(\.id),["storyprogression","usersettings"])
        XCTAssertEqual(slots.map(\.name),["Story Progression","User Settings"])
        XCTAssertEqual(slots.map(\.fileName),["sdimg_StoryProgression","sdimg_UserSettings"])
        XCTAssertEqual(slots.map(\.holdsSettings),[false,true])
        XCTAssertNil(slots[0].about)
    }
    func testLooseFilesAndTheGamesOwnWords()throws {
        let slots=try unpack(slot("","suckerpunchUser4",about:"12:11 | Lethal + | The Thief",game:"PPSA02225"),game:"PPSA02225")
        XCTAssertEqual(slots.map(\.id),["suckerpunchuser4"])
        XCTAssertEqual(slots[0].about,"12:11 | Lethal + | The Thief")
    }
    func testRefusesWhatIsUnclear()throws {
        XCTAssertThrowsError(try unpack(slot("a/","One")+slot("b/","one")))
        XCTAssertThrowsError(try unpack(slot("a/","One",game:"PPSA00001")))
        XCTAssertThrowsError(try unpack(slot("a/","One")+[("stray.bin",Data(count:3))]))
        XCTAssertThrowsError(try unpack(slot("a/","One")+slot("a/b/","Two")))
        XCTAssertThrowsError(try unpack(slot("a/","")))
        XCTAssertThrowsError(try unpack(slot("a/","../x")))
        XCTAssertThrowsError(try unpack([("sdimg_One",Data(count:9000))]))
        XCTAssertThrowsError(try unpack((0..<201).map{("a/\($0)",Data())}))
    }
    func testPackingFillsInTheNewOwner()throws {
        let account="0123456789abcdef"
        var files=slot("","One");files[2].1=sfo(slot:"One",owner:[9,9,9,9,9,9,9,9])
        let found=try unpack(files)
        let packed=folder.appendingPathComponent("packed.zip")
        try SharedSaves.pack(found[0],account:account,to:packed)
        let zip=try ZipArchive(packed)
        XCTAssertEqual(try ParamSFO(zip.data(zip.files[2])).account,account)
        XCTAssertEqual(zip.files.map(\.name),["game.sav","sce_sys/keystone","sce_sys/param.sfo"])
        XCTAssertThrowsError(try SharedSaves.pack(found[0],account:"0000000000000000",to:folder.appendingPathComponent("no.zip")))
    }
    func testNames() {
        XCTAssertEqual(SharedSaves.readable("sdimg_playline0"),"playline0")
        XCTAssertEqual(SharedSaves.readable("UI"),"UI")
        XCTAssertEqual(SharedSaves.readable("suckerpunchUser4"),"suckerpunch User4")
        XCTAssertEqual(SharedSaves.key("SDIMG_Story"),"story")
    }
}
final class SlotNameTests:XCTestCase {
    func testIgnoresNamesThatRepeatTheSlot() {
        XCTAssertNil(SaveInfo.name(["SAVEDATA_DIRECTORY":"playline0","SUBTITLE":"playline0","MAINTITLE":"Kingdom Come"]))
        XCTAssertEqual(SaveInfo.name(["SAVEDATA_DIRECTORY":"a","SUBTITLE":"a","DETAIL":"Trosky"]),"Trosky")
    }
}
