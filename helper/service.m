#import <Foundation/Foundation.h>
#import <xpc/xpc.h>
#import <libproc.h>
#import <sys/stat.h>
#import <signal.h>
#import <pin.h>

#define NAME "local.community.AppSwitch.helper"
static NSString * const launch=@"/bin/launchctl";
static NSString * const h3root=@"/Applications/iNodeClient";
static NSString * const h3mon=@"/Applications/iNodeClient/iNodeMon";
static NSString * const h3auth=@"/Applications/iNodeClient/AuthenMngService";
static NSString * const easy=@"/Applications/EasyConnect.app/Contents/Resources/bin/";
static NSString * const aone=@"/Applications/AOne/AOne.app/Contents/Resources/bin/ctEAO";
static NSString * const sun=@"/Applications/SunloginClient.app/Contents/Helpers/SunloginClient_Helper";

static BOOL trusted(NSString *path) {
    struct stat s;
    return [path.stringByResolvingSymlinksInPath isEqual:path] && !lstat(path.fileSystemRepresentation,&s)
        && S_ISREG(s.st_mode) && s.st_uid==0 && !(s.st_mode & 0022);
}
// Only fixed installed service executable paths are considered. No process IDs
// or paths from the client are accepted, including in a stop request.
static BOOL matches(pid_t p,NSString *path) {
    if(p<=1)return NO;
    struct proc_bsdinfo b={0};
    char buf[PROC_PIDPATHINFO_MAXSIZE]={0};
    if(proc_pidinfo(p,PROC_PIDTBSDINFO,0,&b,sizeof b)!=sizeof b || (b.pbi_uid!=0 && b.pbi_uid!=LOCAL_UID))return NO;
    return proc_pidpath(p,buf,sizeof buf)>0 && strcmp(buf,path.fileSystemRepresentation)==0;
}
static NSArray<NSNumber*> *pids(NSString *path){
    pid_t ids[8192]; int n=proc_listallpids(ids,sizeof ids);
    NSMutableArray *a=[NSMutableArray array];
    for(int i=0;i<n && i<8192;i++) if(matches(ids[i],path)) [a addObject:@(ids[i])];
    return a;
}
static int run(NSString *bin, NSArray<NSString*> *args, NSString **output) {
    NSTask *t=[NSTask new];
    t.executableURL=[NSURL fileURLWithPath:bin]; t.arguments=args;
    t.environment=@{@"PATH":@"/usr/bin:/bin:/usr/sbin:/sbin",@"HOME":@"/var/root",@"LANG":@"C"};
    t.currentDirectoryURL=[NSURL fileURLWithPath:([bin hasPrefix:h3root] ? h3root:@"/")];
    NSFileHandle *sink=[NSFileHandle fileHandleWithNullDevice];
    NSPipe *pipe=output ? [NSPipe pipe] : nil;
    t.standardOutput=pipe ?: sink;t.standardError=sink;t.standardInput=sink;
    if(![t launchAndReturnError:nil])return 255;
    if(output)*output=[[NSString alloc] initWithData:pipe.fileHandleForReading.readDataToEndOfFile encoding:NSUTF8StringEncoding];
    [t waitUntilExit];return t.terminationStatus;
}
static NSString *target(NSString *label){return [@"system/" stringByAppendingString:label];}
static BOOL loaded(NSString *label){return run(launch,@[@"print",target(label)],NULL)==0;}
static int stopJob(NSString *label) {
    if(!loaded(label))return 0;
    int ec=run(launch,@[@"bootout",target(label)],NULL);
    return ec && loaded(label) ? 4:0;
}
static int validateJob(NSString *label,NSString *file,NSString *program){
    if(!trusted(file) || !trusted(program))return 2;
    NSDictionary *d=[NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:file] error:nil];
    NSString *exe=d[@"Program"] ?: [d[@"ProgramArguments"] firstObject];
    return [d[@"Label"] isEqual:label] && [exe isEqual:program] ? 0:2;
}
static int startJob(NSString *label,NSString *file,NSString *program) {
    if(loaded(label))return 0;
    if(validateJob(label,file,program))return 2;
    NSString *flags=nil;
    if(run(launch,@[@"print-disabled",@"system"],&flags)!=0 || !flags)return 3;
    NSString *disabled=[NSString stringWithFormat:@"\"%@\" => disabled",label];
    BOOL restore=[flags containsString:disabled];
    if(restore && run(launch,@[@"enable",target(label)],NULL)!=0)return 3;
    int ec=run(launch,@[@"bootstrap",@"system",file],NULL);
    if(restore && run(launch,@[@"disable",target(label)],NULL)!=0)return 5;
    return ec && !loaded(label) ? 3:0;
}
static NSArray *jobs(int type) {
    switch(type){
        case 1:return @[@[@"com.sangfor.EasyMonitor",@"/Library/LaunchDaemons/com.sangfor.EasyMonitor.plist",[easy stringByAppendingString:@"EasyMonitor"]]];
        case 2:return @[@[@"com.access-one.client",@"/Library/LaunchDaemons/sec-client.plist",aone]];
        case 3:return @[@[@"com.oray.sunlogin.helper",@"/Library/LaunchDaemons/com.oray.sunlogin.helper.plist",sun]];
        case 4:return @[@[@"com.docker.vmnetd",@"/Library/LaunchDaemons/com.docker.vmnetd.plist",@"/Library/PrivilegedHelperTools/com.docker.vmnetd"],@[@"com.docker.socket",@"/Library/LaunchDaemons/com.docker.socket.plist",@"/Library/PrivilegedHelperTools/com.docker.socket"]];
        default:return @[];
    }
}
static int precheck(void){
    if(!trusted(h3auth)||!trusted(h3mon)||!trusted(@"/Library/StartupItems/iNodeAuthService/iNodeAuthService"))return 2;
    for(int k=1;k<=4;k++)for(NSArray *j in jobs(k))
        if(validateJob(j[0],j[1],j[2]))return 2;
    return 0;
}
static int inode(BOOL start) {
    if(!trusted(h3mon)||!trusted(h3auth))return 2;
    if(start){
        if(pids(h3mon).count && pids(h3auth).count)return 0;
        NSString *vendor=@"/Library/StartupItems/iNodeAuthService/iNodeAuthService";
        if(!trusted(vendor))return 2;
        for(NSString *lib in @[@"libiNodeUtility.dylib",@"libdnet.dylib"]){
            NSString *p=[@"/Applications/iNodeClient/iNodeClient.app/Contents/Frameworks/" stringByAppendingString:lib];
            if([NSFileManager.defaultManager fileExistsAtPath:p])return 2;
        }
        if(run(@"/bin/sh",@[vendor,@"start"],NULL))return 6;
        for(int i=0;i<20;i++){if(pids(h3mon).count && pids(h3auth).count)return 0;usleep(500000);}
        return 6;
    }
    if(pids(@"/Applications/iNodeClient/iNodeClient.app/Contents/MacOS/iNodeTray").count)return 4;
    if(stopJob(@"com.h3c.inodeclient.backend"))return 4;
    for(NSString *bin in @[h3mon,h3auth]) {
        if(pids(bin).count) {
            run(bin,@[@"-k"],NULL);
            for(int i=0;i<20 && pids(bin).count;i++)usleep(500000);
            if(pids(bin).count)return 4;
        }
    }
    return 0;
}
static int control(int64_t op) {
    if(op==0)return 0;
    if(op==11)return precheck();
    if(op<1 || op>10)return 1;
    int type=(int)(op-1)/2;
    BOOL start=op%2==1;
    if(type==0)return inode(start);
    NSArray *items=jobs(type);
    if(start) {
        for(NSArray *j in items){
            if(type==4 && ![NSFileManager.defaultManager fileExistsAtPath:j[1]])continue;
            int err=startJob(j[0],j[1],j[2]);if(err)return err;
        }
        return 0;
    }
    for(NSArray *j in items.reverseObjectEnumerator)if(stopJob(j[0]))return 4;
    if(type==3 && stopJob(@"com.oray.sunlogin.service"))return 4;
    if(type==4)return 0;
    usleep(700000);
    NSMutableArray *known=[NSMutableArray array];
    if(type==1)for(NSString *suffix in @[@"EasyMonitor",@"ECAgent",@"svpnservice",@"CSClient.app/Contents/MacOS/CSClient",@"RSessionClient.app/Contents/MacOS/RSessionClient"])
        [known addObject:[easy stringByAppendingString:suffix]];
    if(type==2)[known addObject:aone];
    if(type==3)[known addObject:sun];
    for(NSString *p in known)for(NSNumber *n in pids(p))
        if(matches(n.intValue,p))kill(n.intValue,SIGTERM);
    return 0;
}
static uint64_t revision=0;
static void expire(void) {
    uint64_t ticket=++revision;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,12*NSEC_PER_SEC),dispatch_get_main_queue(),^{
        if(ticket==revision)exit(0);
    });
}
int main(int argc,const char *argv[]) {
 @autoreleasepool {
    if(argc==2 && !strcmp(argv[1],"--preflight"))return precheck();
    if(geteuid()!=0 || argc!=1)return 1;
    dispatch_queue_t q=dispatch_get_main_queue();
    xpc_connection_t server=xpc_connection_create_mach_service(NAME,q,XPC_CONNECTION_MACH_SERVICE_LISTENER);
    if(!server)return 2;
    xpc_connection_set_event_handler(server,^(xpc_object_t conn){
        if(xpc_get_type(conn)!=XPC_TYPE_CONNECTION)return;
        xpc_connection_set_target_queue(conn,q);
        if(xpc_connection_set_peer_code_signing_requirement(conn,CLIENT_REQUIREMENT)!=0){
            xpc_connection_cancel(conn);return;
        }
        xpc_connection_set_event_handler(conn,^(xpc_object_t m){
            @autoreleasepool{
                if(xpc_get_type(m)!=XPC_TYPE_DICTIONARY)return;
                xpc_object_t reply=xpc_dictionary_create_reply(m);if(!reply)return;
                int status=1;
                xpc_object_t op=xpc_dictionary_get_value(m,"op");
                if(xpc_connection_get_euid(conn)==LOCAL_UID && xpc_dictionary_get_count(m)==1 && op && xpc_get_type(op)==XPC_TYPE_INT64){
                    @try { status=control(xpc_int64_get_value(op)); }
                    @catch(NSException *ex) {status=2;}
                    expire();
                }
                xpc_dictionary_set_int64(reply,"status",status);
                xpc_dictionary_set_uint64(reply,"version",2);
                xpc_connection_send_message(conn,reply);
            }
        });
        xpc_connection_activate(conn);
    });
    xpc_connection_activate(server);
    expire();
    dispatch_main();
 }
}

