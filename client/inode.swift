let inodeStart = #"""
set -eu
cd /Applications/iNodeClient
test -x /Applications/iNodeClient/iNodeClient.app/Contents/MacOS/iNodeTray
test -x /Applications/iNodeClient/iNodeMon
test -x /Applications/iNodeClient/AuthenMngService
# Use the installed H3C startup routine only for this session.
for lib in libiNodeUtility.dylib libdnet.dylib; do
  if [ -e "iNodeClient.app/Contents/Frameworks/$lib" ]; then
    echo 'iNode 版本已经变化，未调用旧版启动脚本。' >&2
    exit 1
  fi
done
if ! /usr/bin/pgrep -x AuthenMngService >/dev/null || ! /usr/bin/pgrep -x iNodeMon >/dev/null; then
  /bin/sh /Library/StartupItems/iNodeAuthService/iNodeAuthService start </dev/null >/dev/null 2>&1
fi
for n in 1 2 3 4 5 6 7 8 9 10; do
  if /usr/bin/pgrep -x AuthenMngService >/dev/null && /usr/bin/pgrep -x iNodeMon >/dev/null; then exit 0; fi
  /bin/sleep 1
done
echo '认证服务暂未就绪。请重新打开开关检查状态，必要时选择停用。' >&2
exit 1
"""#
let inodeStop = #"""
set -eu
cd /Applications/iNodeClient
if /usr/bin/pgrep -x iNodeTray >/dev/null; then
  echo '请先在 iNode 中断开连接，再从菜单栏退出客户端。' >&2
  exit 1
fi
if /bin/launchctl print system/com.h3c.inodeclient.backend >/dev/null 2>&1; then
  /bin/launchctl bootout system/com.h3c.inodeclient.backend
fi
for proc in iNodeMon AuthenMngService; do
  if /usr/bin/pgrep -x "$proc" >/dev/null; then
    "/Applications/iNodeClient/$proc" -k </dev/null >/dev/null 2>&1 || true
    for n in 1 2 3 4 5 6 7 8 9 10; do
      if ! /usr/bin/pgrep -x "$proc" >/dev/null; then break; fi
      /bin/sleep 1
    done
    if /usr/bin/pgrep -x "$proc" >/dev/null; then
      echo "$proc 仍在运行，未强制结束。请检查办公网连接。" >&2
      exit 1
    fi
  fi
done
if /bin/launchctl print system/com.h3c.inodeclient.backend >/dev/null 2>&1 || /usr/bin/pgrep -x 'iNodeMon|AuthenMngService' >/dev/null; then
  echo '后台服务仍在运行，请稍后再检查。' >&2
  exit 1
fi
"""#
