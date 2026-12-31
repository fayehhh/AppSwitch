// Offline checks only. Do not signal processes, read user configuration or install a helper.
precondition(Layout.columns(Layout.size(NSSize(width:1512,height:870),10,false).width-52)==1)
precondition(Layout.columns(1200-52)==3)
for input in ["0","65536","-1","8080x","1.2",""] {precondition(PortReview.validate(input)==nil)}
precondition(PortReview.validate(" 8080 ")==8080 && PortReview.validate("65535")==65535)
let item=Item.custom(Added(path:"/Applications/Demo App.app",bundle:"org.example.demo",exe:"/Applications/Demo App.app/Contents/MacOS/Main",title:"Demo"))
let lines="10 \(getuid()) 3.5 4096 \(item.exe)\n11 \(getuid()) 1.0 2048 \(item.path)/Contents/Helper\n12 \(getuid()) 50.0 8790 \(item.path).other/Contents/Test"
let live=parseState(ps:lines,labels:[],installed:[item],items:[item])[item]!
precondition(live.front && live.processes.count==2 && live.usage?.percent==4.5 && live.usage?.residentKB==6144)
let sockets=[LocalSocket(port:8081,kind:1,generation:1),LocalSocket(port:8080,kind:1,generation:2),LocalSocket(port:8080,kind:1,generation:3),LocalSocket(port:8080,kind:2,generation:4)]
let owner=PortOwner(id:OwnerID(pid:0,start:0,path:item.exe),canStop:false,appName:item.title,sockets:sockets)
precondition(owner.entries.map(\.port)==[8080,8080,8081])
let dir=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/tests/"+UUID().uuidString)
let store=Store(file:dir.appendingPathComponent("list.json"))
try store.save([item],hidden:[Item.easy.bundle])
let saved=try store.read()
precondition(saved.list==[item] && saved.hidden==Set([Item.easy.bundle]))
let id=DiskID(store.file.path)!
let privateFile=Candidate(path:store.file.path,stamp:id,type:.data,name:"fixture")
precondition(!privateFile.chosen)
try FileManager.default.removeItem(at:store.file)
try FileManager.default.removeItem(at:dir)
print("PASS: layout, port checks, process matching, usage, list persistence, data defaults")
