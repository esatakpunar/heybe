func XCTUnwrap<T>(_ value:T?) throws -> T {guard let value else {throw HistoryFiles.Failure.unsafeFile};return value}
func XCTAssertTrue(_ value:Bool) {precondition(value,"Synthetic fixture creation failed")}
import AppKit
import SwiftUI
import Darwin
import QuartzCore

@MainActor final class HarnessClipboard: ClipboardSource {
 var count = 17000
 var values: [[NSPasteboard.PasteboardType: Data]] = [[.string: Data("old synthetic clipboard must not import".utf8)]]
 var changeCount: Int { count }
 var itemTypes: [[NSPasteboard.PasteboardType]] { values.map {Array($0.keys)} }
 func data(forType type: NSPasteboard.PasteboardType,at index:Int)->Data? {values[index][type]}
 func inject(){count += 1; values = [[.string:Data("New synthetic text 👋\n第二行\nmultiline capture".utf8)]]}
 func injectLink(){count += 1; values = [[.string:Data("https://youtu.be/jNQXAC9IVRw?t=20".utf8)]]}
 func injectText(_ text:String){count += 1;values = [[.string:Data(text.utf8)]]}
}
@MainActor final class HarnessDelegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
 var f:SyntheticFixture!
 var line:Line!
 var delegate:AppDelegate!
 var store:LibraryStore!
 let clipboard=HarnessClipboard()
 lazy var dedupWatcher=TextClipboardWatcher(source:clipboard,onText:{[weak self] in self?.delegate.receiveCopiedText($0)},capturesText:{true})
 // Native-copy coverage is explicitly opt-in. Starting the watcher skips the
 // existing general clipboard; only the fixed fixture values reach the store
 // or telemetry. Cua performs the real Cmd-C in this selectable NSTextView.
 let nativeTextVariants:[(String,String)]=[
  ("Raw text","Restoran Listesi Çıkart"),
  ("Trailing LF","Restoran Listesi Çıkart\n"),
  ("Trailing CRLF","Restoran Listesi Çıkart\r\n"),
  ("NFD text","Restoran Listesi Çıkart".decomposedStringWithCanonicalMapping),
  ("Distinct text B","Synthetic native distinct text B")
 ]
 lazy var nativeTextWatcher=TextClipboardWatcher(source:SystemClipboardSource(),onText:{[weak self] in self?.receiveNativeFixtureText($0)},capturesText:{[weak self] in self?.nativeTextCopyWindow?.isVisible == true})
 var nativeTextCopyWindow:NSPanel?
 var nativeTextView:NSTextView?
 var nativeTextVariant="Raw text"
 var nativeTextCaptures=[[String:Any]]()
 let copyBoard=NSPasteboard(name:NSPasteboard.Name("local.clipboardline.library-ui-copy"))
 let mockPasteTargetPID:pid_t=424242
 let mockPasteField=NSObject()
 var mockPasteActivating=false
 var mockPasteRequests=0
 var mockPasteTargetPIDs=[pid_t]()
 var mockPasteText=""
 var copies=0
 var lastCopiedImagePath=""
 var lastCopiedImageSize=[Int]()
 var received=0
 var pointerEvents:[[String:Any]]=[]
 var pointerMonitor:Any?
 var embeddedReceiver:DropReceiver?
 var receiverEntries=0
 var receiverUpdates=0
 var receiverPreparations=0
 var receivedTypes:[String]=[]
 var controlsWindow:NSPanel?
 var fixtureActions:[() -> Void]=[]
 var markupFixtureID:UUID?
 var timer:Timer?
 let output=Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("local/validation/current")
 func applicationDidFinishLaunching(_ n:Notification){
  do {
   try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
   f=try SyntheticFixture(folderRoot: output.appendingPathComponent("fixtures"))
   store=try LibraryStore(defaults:f.defaults,inbox:f.inbox,now:{self.f.date},moveToTrash:fixtureTrash(f.folder))
   line=Line(defaults:f.defaults,inbox:f.inbox,now:{self.f.date},moveToTrash:fixtureTrash(f.folder),
     copyImage:{url in self.lastCopiedImagePath=url.path;self.lastCopiedImageSize=(try? Data(contentsOf:url)).flatMap{NSBitmapImageRep(data:$0)}.map{[$0.pixelsWide,$0.pixelsHigh]} ?? [];self.copies += 1},library:store)
   for i in 0..<14 {
    let url=try f.image(owned:i%3 != 0)
    let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:800,pixelsHigh:500,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
    NSColor(calibratedHue:CGFloat(i%8)/8,saturation:0.7,brightness:0.65,alpha:1).setFill();NSBezierPath(rect:NSRect(x:0,y:0,width:800,height:500)).fill()
    ("Synthetic image \(i)" as NSString).draw(at:NSPoint(x:80,y:200),withAttributes:[.font:NSFont.systemFont(ofSize:55),.foregroundColor:NSColor.white])
    NSGraphicsContext.restoreGraphicsState();try rep.representation(using:.png,properties:[:])!.write(to:url)
    line.hang(url)
   }
   for i in 0..<14 {line.texts.add("Synthetic text \(i) 🌍\nA second line\nThird line")}
   let ideas=try store.createCollection("Video ideas"), references=try store.createCollection("References")
   for i in 0..<8 {
    let url=URL(string:i == 0 ? "https://youtu.be/jNQXAC9IVRw" : "https://example.com/reference/\(i)")!
    var thumbnail = self.line.items[i].url.path
    if i == 0 {
     let context = CGContext(data:nil,width:480,height:360,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
     context.setFillColor(NSColor.black.cgColor);context.fill(CGRect(x:0,y:0,width:480,height:360))
     context.setFillColor(NSColor.systemTeal.cgColor);context.fill(CGRect(x:0,y:45,width:480,height:270))
     let image=NSBitmapImageRep(cgImage:context.makeImage()!),file=f.folder.appendingPathComponent("youtube-letterbox.png")
     try image.representation(using:.png,properties:[:])!.write(to:file);thumbnail=file.path
    }
    if let record=line.links.add(url) {try store.update(record.id){$0.title=i == 0 ? "Me at the zoo — synthetic preview" : "Synthetic reference \(i)";$0.author="Example channel";$0.thumbnailPath=thumbnail;$0.metadataState="ready"};if i%2 == 0 {try store.assign([record.id],to:ideas)} }
   }
   try store.toggleFavorite(Array(line.items.prefix(6).map(\.id))+Array(line.texts.entries.prefix(5).map(\.id)))
   try store.assign(Array(line.items.prefix(4).map(\.id)),to:references)
   try store.addTag("thumbnail",to:Array(line.items.prefix(3).map(\.id)))
   try store.addTag("script",to:Array(line.texts.entries.prefix(3).map(\.id)))
   UserDefaults.standard.set(true,forKey:"welcomed")
   UserDefaults.standard.set([:],forKey:"shortcut")
   UserDefaults.standard.set(true,forKey:"inboxOffered")
   UserDefaults.standard.set(false,forKey:"clipboardEnabled")
   UserDefaults.standard.set(false,forKey:"textClipboardEnabled")
   UserDefaults.standard.set(false,forKey:"linkClipboardEnabled")
   UserDefaults.standard.set(false,forKey:"linkMetadataEnabled")
   UserDefaults.standard.set(false,forKey:"inboxEnabled")
   copyBoard.clearContents()
   // The harness exercises the full application paste route, while every
   // destination/permission/event operation stays synthetic. No AX access,
   // real app activation or OS key injection is performed by this fixture.
   let ownPID=ProcessInfo.processInfo.processIdentifier
   let pasteEnvironment=DirectPasteCoordinator.Environment(ownPID:ownPID,
    trusted:{true},
    frontmostPID:{
     if self.mockPasteActivating{return self.mockPasteTargetPID}
     return NSApp.keyWindow?.isVisible == true ? ownPID : self.mockPasteTargetPID
    },
    running:{$0 == self.mockPasteTargetPID},
    focusedField:{$0 == self.mockPasteTargetPID ? .init(identity:self.mockPasteField,editable:true,secure:false) : nil},
    sameField:{$0.identity === $1.identity},
    activate:{pid in guard pid == self.mockPasteTargetPID else{return false};self.mockPasteActivating=true;return true},
    write:{ClipboardTransfer.write($0,to:self.copyBoard)},
    sendPaste:{pid in
     guard pid == self.mockPasteTargetPID else{return false}
     self.mockPasteRequests += 1;self.mockPasteTargetPIDs.append(pid)
     self.mockPasteText=self.copyBoard.string(forType:.string) ?? ""
     self.mockPasteActivating=false;return true
    },
    pause:{await Task.yield()})
   let simulatedPaste=DirectPasteCoordinator(environment:pasteEnvironment)
   simulatedPaste.captureTarget()
   delegate=AppDelegate(line:line,clipboardSource:clipboard,watchesFiles:false,copyPasteboard:copyBoard,directPaste:simulatedPaste)
   delegate.applicationDidFinishLaunching(n)
   let menu=NSMenu(), app=NSMenu(), item=NSMenuItem(title:"ClipboardLine UI Test",action:nil,keyEquivalent:"")
   app.addItem(ClosureMenuItem("Settings…",key:","){self.delegate.showSettings()})
   app.addItem(ClosureMenuItem("Add 200 synthetic images"){self.addStressImages()})
   app.addItem(ClosureMenuItem("Show drop receiver"){self.showReceiver()})
   app.addItem(ClosureMenuItem("Inject new synthetic text"){self.clipboard.inject()})
   app.addItem(ClosureMenuItem("Inject synthetic URL"){self.clipboard.injectLink()})
   app.addItem(ClosureMenuItem("Open native text copy fixture"){self.openNativeTextCopyFixture()})
   app.addItem(ClosureMenuItem("Open library"){self.delegate.showLibrary()})
   app.addItem(ClosureMenuItem("Open image markup fixture"){self.openImageMarkupFixture()})
   app.addItem(ClosureMenuItem("Narrow markup viewport"){self.resizeMarkupFixture(width:620)})
   app.addItem(ClosureMenuItem("Wide markup viewport"){self.resizeMarkupFixture(width:1100)})
   app.addItem(ClosureMenuItem("Open commands"){self.delegate.showCommands()})
   app.addItem(ClosureMenuItem("Add 10,000 library records"){self.addLibraryStress()})
   app.addItem(ClosureMenuItem("Show panel"){self.openPanel()})
   app.addItem(ClosureMenuItem("Finish test",key:"q"){NSApp.terminate(nil)})
   item.submenu=app; menu.addItem(item)
   let settings=NSMenuItem(title:"Feature settings",action:nil,keyEquivalent:"")
   let settingsMenu=NSMenu(); settingsMenu.delegate=delegate
   settings.submenu=settingsMenu;menu.addItem(settings);NSApp.mainMenu=menu
   EditingMenu.install()
   pointerMonitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp]) { e in
    MainActor.assumeIsolated {
     if let w=e.window, let c=w.contentView {let p=c.convert(e.locationInWindow,from:nil);let h=c.hitTest(c.convert(p,to:c.superview));self.pointerEvents.append(["mouse":[NSEvent.mouseLocation.x,NSEvent.mouseLocation.y],"screen":[w.convertPoint(toScreen:e.locationInWindow).x,w.convertPoint(toScreen:e.locationInWindow).y],"type":e.type.rawValue,"window":w.title,"point":[p.x,p.y],"hit":h.map{String(describing:type(of:$0))} ?? "none"]);self.pointerEvents=Array(self.pointerEvents.suffix(20))}
    };return e
   }
   timer=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){_ in MainActor.assumeIsolated{self.record()}}
   delegate.showLibrary()
   installFixtureControls()
  }catch{fatalError("Synthetic harness setup failed")}
 }
 func installFixtureControls(){
  guard let window=delegate.libraryController?.window,let content=window.contentView else{return}
  let shell=NSView(frame:content.frame)
  content.translatesAutoresizingMaskIntoConstraints=false;shell.addSubview(content)
  NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo:shell.leadingAnchor),content.trailingAnchor.constraint(equalTo:shell.trailingAnchor),content.topAnchor.constraint(equalTo:shell.topAnchor),content.bottomAnchor.constraint(equalTo:shell.bottomAnchor)])
  let button=NSButton(title:"Fixture tools",target:self,action:#selector(showFixtureControls))
  button.bezelStyle = .rounded;button.frame=NSRect(x:22,y:48,width:160,height:28);button.setAccessibilityLabel("Fixture tools")
  shell.addSubview(button);window.contentView=shell
 }
 @objc func showFixtureControls(){
  if let controlsWindow {controlsWindow.makeKeyAndOrderFront(nil);return}
  let actions:[(String,() -> Void)]=[
   ("Show library",{self.delegate.showLibrary()}),
   ("Show panel",{self.openPanel()}),
   ("Open image markup fixture",{self.openImageMarkupFixture()}),
   ("Open commands",{self.delegate.showCommands()}),
   ("Add 200 synthetic images",{self.addStressImages();self.openPanel()}),
   ("Add 10,000 library records",{self.addLibraryStress();self.delegate.showLibrary()}),
   ("Add image search fixtures",{self.addSearchFixtures();self.delegate.showLibrary()}),
   ("Inject synthetic text",{self.clipboard.inject();self.delegate.libraryController?.window?.makeKeyAndOrderFront(nil)}),
   ("Inject synthetic URL",{self.clipboard.injectLink();self.delegate.libraryController?.window?.makeKeyAndOrderFront(nil)}),
   ("Copy dedup text A",{self.copyDedupText("Synthetic exact repeat A 🌍\nSecond line");self.delegate.showLibrary()}),
   ("Copy dedup text B",{self.copyDedupText("Synthetic distinct text B");self.delegate.showLibrary()}),
   ("Open native text copy fixture",{self.openNativeTextCopyFixture()}),
   ("Show drop receiver",{self.delegate.libraryController?.window?.makeKeyAndOrderFront(nil);self.showReceiver()}),
   ("Light appearance",{NSApp.appearance=NSAppearance(named:.aqua);self.delegate.showLibrary()}),
   ("Dark appearance",{NSApp.appearance=NSAppearance(named:.darkAqua);self.delegate.showLibrary()}),
   ("Finish test",{NSApp.terminate(nil)})
  ]
  fixtureActions=actions.map(\.1)
  let stack=NSStackView();stack.orientation = .vertical;stack.spacing=9;stack.alignment = .leading;stack.translatesAutoresizingMaskIntoConstraints=false
  for (index,action) in actions.enumerated(){let button=NSButton(title:action.0,target:self,action:#selector(runFixtureAction(_:)));button.tag=index;button.bezelStyle = .rounded;button.setAccessibilityLabel(action.0);stack.addArrangedSubview(button)}
  let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:320,height:CGFloat(actions.count)*35+40),styleMask:[.titled,.closable],backing:.buffered,defer:false)
  panel.title="Fixture tools — ClipboardLine UI Test";panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.collectionBehavior=[.fullScreenAuxiliary,.canJoinAllSpaces]
  panel.contentView!.addSubview(stack)
  NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo:panel.contentView!.leadingAnchor,constant:20),stack.topAnchor.constraint(equalTo:panel.contentView!.topAnchor,constant:20)])
  panel.center();controlsWindow=panel;panel.makeKeyAndOrderFront(nil)
 }
 @objc func runFixtureAction(_ sender:NSButton){
  guard fixtureActions.indices.contains(sender.tag) else{return}
  controlsWindow?.orderOut(nil);fixtureActions[sender.tag]()
 }
 func copyDedupText(_ value:String){
  f.date.addTimeInterval(1);dedupWatcher.start();clipboard.injectText(value);dedupWatcher.check()
 }
 func openNativeTextCopyFixture(){
  controlsWindow?.orderOut(nil)
  if let nativeTextCopyWindow {
   nativeTextCopyWindow.makeKeyAndOrderFront(nil)
   nativeTextWatcher.start();selectNativeTextVariant(at:0);return
  }
  let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:720,height:360),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
  panel.title="Native text copy fixture — ClipboardLine UI Test"
  panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false;panel.delegate=self
  panel.minSize=NSSize(width:640,height:330)
  let stack=NSStackView();stack.orientation = .vertical;stack.alignment = .leading;stack.spacing=12;stack.translatesAutoresizingMaskIntoConstraints=false
  let heading=NSTextField(labelWithString:"Select a fixed variant, then press ⌘C. Copy A → B → A to check order.")
  heading.font = .systemFont(ofSize:14,weight:.medium);stack.addArrangedSubview(heading)
  let buttons=NSStackView();buttons.orientation = .horizontal;buttons.spacing=8
  for (index,variant) in nativeTextVariants.enumerated(){
   let button=NSButton(title:variant.0,target:self,action:#selector(selectNativeTextVariant(_:)))
   button.tag=index;button.bezelStyle = .rounded;button.setAccessibilityLabel("Select "+variant.0);buttons.addArrangedSubview(button)
  }
  stack.addArrangedSubview(buttons)
  let scroll=NSScrollView();scroll.hasVerticalScroller=true;scroll.borderType = .bezelBorder;scroll.translatesAutoresizingMaskIntoConstraints=false
  let textView=NSTextView(frame:NSRect(x:0,y:0,width:660,height:160))
  textView.isEditable=false;textView.isSelectable=true;textView.isRichText=false
  textView.font = .monospacedSystemFont(ofSize:19,weight:.regular);textView.textContainerInset=NSSize(width:14,height:14)
  textView.isHorizontallyResizable=false;textView.isVerticallyResizable=true;textView.autoresizingMask=[.width]
  textView.textContainer?.widthTracksTextView=true;textView.setAccessibilityLabel("Native fixed text copy source")
  scroll.documentView=textView;stack.addArrangedSubview(scroll)
  let footer=NSTextField(labelWithString:"Native watcher is active only while this fixture is open. Close it to stop capture.")
  footer.font = .systemFont(ofSize:12);footer.textColor = .secondaryLabelColor;stack.addArrangedSubview(footer)
  panel.contentView!.addSubview(stack)
  NSLayoutConstraint.activate([
   stack.leadingAnchor.constraint(equalTo:panel.contentView!.leadingAnchor,constant:20),stack.trailingAnchor.constraint(equalTo:panel.contentView!.trailingAnchor,constant:-20),
   stack.topAnchor.constraint(equalTo:panel.contentView!.topAnchor,constant:20),stack.bottomAnchor.constraint(equalTo:panel.contentView!.bottomAnchor,constant:-20),
   scroll.widthAnchor.constraint(equalTo:stack.widthAnchor),scroll.heightAnchor.constraint(greaterThanOrEqualToConstant:150)
  ])
  nativeTextCopyWindow=panel;nativeTextView=textView
  panel.center();panel.makeKeyAndOrderFront(nil);nativeTextWatcher.start();selectNativeTextVariant(at:0)
 }
 @objc func selectNativeTextVariant(_ sender:NSButton){selectNativeTextVariant(at:sender.tag)}
 func selectNativeTextVariant(at index:Int){
  guard nativeTextVariants.indices.contains(index),let view=nativeTextView else{return}
  let variant=nativeTextVariants[index];nativeTextVariant=variant.0;view.string=variant.1
  nativeTextCopyWindow?.makeFirstResponder(view);view.setSelectedRange(NSRange(location:0,length:(variant.1 as NSString).length))
 }
 func receiveNativeFixtureText(_ value:String){
  guard nativeTextCopyWindow?.isVisible == true,
        nativeTextVariants.contains(where:{$0.1.utf8.elementsEqual(value.utf8)}) else{return}
  f.date.addTimeInterval(1);delegate.receiveCopiedText(value)
  nativeTextCaptures.append(["text":value,"bytes":value.utf8.count,"scalars":value.unicodeScalars.map{String(format:"U+%04X",$0.value)},"texts":line.texts.entries.count])
  nativeTextCaptures=Array(nativeTextCaptures.suffix(20));record()
 }
 func windowWillClose(_ notification:Notification){
  if let window=notification.object as? NSWindow,window === nativeTextCopyWindow {nativeTextWatcher.stop()}
 }
 func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {delegate.showSettings();return true}
 func addStressImages(){
  do {for _ in 0..<200 {line.hang(try f.image())}}catch{line.notice="Synthetic stress fixture failed"}
 }
 func addLibraryStress(){
  guard let source=line.items.first?.url,let pixels=try? Data(contentsOf:source) else{return}
  do {
   var records=[LibraryRecord]()
   for i in 0..<10000 {
    let kind:LibraryKind=i<1000 ? .image : i<4000 ? .link : .text
    var record=LibraryRecord(id:UUID(),kind:kind,createdAt:f.date.addingTimeInterval(Double(i)),updatedAt:f.date)
    record.retainedAt=f.date;record.onShelf=false;record.title="Stress fixture \(i)";record.metadataState="ready"
    if kind == .image {let url=try f.image();try pixels.write(to:url);record.path=url.path}
    else if kind == .text {record.text="Synthetic searchable note \(i) · İstanbul 中文\nLine two\nLine three"}
    else {record.originalURL="https://example.com/stress/\(i)";record.normalizedURL=LinkIdentity.normalized(URL(string:record.originalURL!)!)}
    records.append(record)
   }
   try store.importRecords(records)
  }catch{line.notice="Synthetic stress fixture failed"}
 }
 func addSearchFixtures(){
  do {
   for i in 0..<4 {
    let url=try f.image(), rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:800,pixelsHigh:500,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
    NSColor.white.setFill();NSBezierPath(rect:NSRect(x:0,y:0,width:800,height:500)).fill()
    if i == 0 {NSColor.red.setFill();NSBezierPath(ovalIn:NSRect(x:220,y:70,width:360,height:360)).fill()}
    else if i == 1 {NSColor.blue.setFill();NSBezierPath(rect:NSRect(x:220,y:70,width:360,height:360)).fill()}
    else if i == 2 {NSColor.green.setFill();let p=NSBezierPath();p.move(to:NSPoint(x:400,y:440));p.line(to:NSPoint(x:170,y:60));p.line(to:NSPoint(x:630,y:60));p.close();p.fill()}
    else {("ORBITAL 8427\nİstanbul sahne notu" as NSString).draw(at:NSPoint(x:50,y:200),withAttributes:[.font:NSFont.systemFont(ofSize:48),.foregroundColor:NSColor.black])}
    NSGraphicsContext.restoreGraphicsState();try rep.representation(using:.png,properties:[:])!.write(to:url)
    if let id=line.hang(url) {try store.retain([id])}
   }
  }catch{line.notice="Search fixture creation failed"}
 }
 func showReceiver(){
  guard let window=delegate.libraryController?.window,let content=window.contentView else{return}
  if embeddedReceiver == nil {
   // Keep source and destination in the same Computer Use window crop.
   // Entry/update telemetry is separate from an actual accepted drop.
   let receiver=DropReceiver(frame:NSRect(x:22,y:100,width:185,height:140))
   receiver.onEnter={types in self.receiverEntries += 1;self.receivedTypes=types}
   receiver.onUpdate={self.receiverUpdates += 1}
   receiver.onPrepare={self.receiverPreparations += 1}
   receiver.onDrop={count,types in self.received=count;self.receivedTypes=types}
   content.addSubview(receiver);embeddedReceiver=receiver
  }
  window.makeKeyAndOrderFront(nil)
 }
 func openPanel(){
  controlsWindow?.orderOut(nil);delegate.libraryController?.window?.orderOut(nil)
  delegate.setRevealed(true)
 }
 func openImageMarkupFixture(){
  let available=line.items.filter{!$0.isRecording}
  let id=markupFixtureID.flatMap{candidate in available.first{$0.id == candidate}?.id} ?? available.first?.id
  guard let id else{return}
  markupFixtureID=id;controlsWindow?.orderOut(nil);delegate.libraryController?.window?.orderOut(nil)
  openPanel();delegate.showPanelPreview(id);delegate.preview?.beginMarkup()
 }
 func resizeMarkupFixture(width:CGFloat){
  guard let preview=delegate.preview,preview.isMarkupEditing else{return}
  var frame=preview.window.frame
  let visible=preview.window.screen?.visibleFrame ?? frame,center=frame.midX
  frame.size.width=min(width,max(240,visible.width-24))
  frame.origin.x=max(visible.minX,min(visible.maxX-frame.width,center-frame.width/2))
  preview.window.setFrame(frame,display:true)
 }
 /// Synthetic counters only, so a UI run can be checked from its JSON file.
 func record(){
  let rows=delegate.panelModel?.rows ?? []
  let state:[String:Any]=["panelVisible":delegate.isRevealed,"panelQuery":delegate.panelModel?.query ?? "","panelRows":rows.count,
   "selected":(delegate.panelModel?.selectedIDs ?? []).map(\.uuidString).sorted(),
   "images":line.items.count,"texts":line.texts.entries.count,"links":line.links.entries.count,"libraryRecords":(try? store.queryIDs(LibraryQuery()).count) ?? -1,
   "copies":copies,"copiedText":copyBoard.string(forType:.string) ?? "","copiedImagePath":lastCopiedImagePath,"copiedImageSize":lastCopiedImageSize,
   "pasteRequests":mockPasteRequests,"pastedText":mockPasteText,"received":received,"receiverEntries":receiverEntries,"receiverUpdates":receiverUpdates,
   "receiverPreparations":receiverPreparations,"receivedTypes":receivedTypes,"nativeText":nativeTextCaptures,"pointer":pointerEvents]
  if let data=try? JSONSerialization.data(withJSONObject:state,options:[.prettyPrinted,.sortedKeys]) {try? data.write(to:output.appendingPathComponent("state.json"))}
 }
 func applicationWillTerminate(_ n:Notification){
  nativeTextWatcher.stop();record();timer?.invalidate();delegate.applicationWillTerminate(n)
  TextClipboardWatcher.isEnabled=false;ClipboardWatcher.isEnabled=false
  if !LanguagePreferences.relaunching {UserDefaults.standard.removePersistentDomain(forName:"local.clipboardline.uitests")}
  f.cleanup()
 }
}
final class DropReceiver:NSView {
 var onEnter:(([String])->Void)?
 var onUpdate:(()->Void)?
 var onPrepare:(()->Void)?
 var onDrop:((Int,[String])->Void)?
 var receivedCount=0
 override init(frame:NSRect){super.init(frame:frame);registerForDraggedTypes([.fileURL,.string,.png]);setAccessibilityElement(true);setAccessibilityLabel("Drop generated items here")}
 required init?(coder:NSCoder){fatalError()}
 override func draw(_ rect:NSRect){NSColor.systemBlue.setFill();bounds.fill();((receivedCount > 0 ? "Received \(receivedCount) items" : "Drop generated\nitems here") as NSString).draw(at:NSPoint(x:20,y:60),withAttributes:[.font:NSFont.systemFont(ofSize:18),.foregroundColor:NSColor.white])}
 override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {onEnter?(sender.draggingPasteboard.types?.map(\.rawValue) ?? []);return .copy}
 override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {onUpdate?();return .copy}
 override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool {onPrepare?();return true}
 override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
  receivedCount=sender.draggingPasteboard.pasteboardItems?.count ?? 0
  onDrop?(receivedCount,sender.draggingPasteboard.types?.map(\.rawValue) ?? []);setAccessibilityLabel("Received \(receivedCount) generated items");needsDisplay=true;return true
 }
}
@main enum HarnessMain {
 @MainActor static func main(){let app=NSApplication.shared;let delegate=HarnessDelegate();app.delegate=delegate;app.setActivationPolicy(.regular);app.run();_ = delegate}
}
