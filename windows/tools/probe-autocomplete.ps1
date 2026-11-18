# 주소창 자동완성 흉내: 한글 글자가 끝나면 뒤에 hub.com을 선택된 채 붙이는 시험 페이지에서 한글 상태로 git을 치고 결과를 본다.
# tools/windows_pc.sh desktop 2 로 바탕화면 세션에서 실행 (Chrome 임시 프로필, 사용자 창은 안 건드림).
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class W {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("imm32.dll")] public static extern IntPtr ImmGetDefaultIMEWnd(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  public static string Title() { var s = new StringBuilder(512); GetWindowText(GetForegroundWindow(), s, 512); return s.ToString(); }
  public static int Hangul() { return (int)SendMessage(ImmGetDefaultIMEWnd(GetForegroundWindow()), 0x283, (IntPtr)5, IntPtr.Zero); }
  public static void Key(byte vk) { keybd_event(vk, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(30); keybd_event(vk, 0, 2, UIntPtr.Zero); System.Threading.Thread.Sleep(90); }
}
"@
$app = 'C:\Users\R\Documents\itda-keyboard\app\KeyboardItda.exe'
if (-not (Get-Process KeyboardItda -ErrorAction SilentlyContinue)) { Start-Process $app; Start-Sleep 3 }
$temp = [IO.Path]::GetTempPath()
$page = Join-Path $temp 'kbitda-autocomplete.html'
@'
<!doctype html><meta charset=utf-8><title>kbitda|</title>
<input id=f autofocus style="width:90%;font-size:20px">
<script>
const f = document.getElementById('f');
f.addEventListener('compositionend', () => setTimeout(() => {
  if (f.value.endsWith('hub.com')) return;
  const at = f.value.length; f.value += 'hub.com'; f.setSelectionRange(at, f.value.length);
}, 0));
setInterval(() => { document.title = 'kbitda|' + f.value + '|'; }, 100);
</script>
'@ | Set-Content -Encoding utf8 $page
$results = @()
foreach ($run in 1..3) {
  Start-Process 'C:\Program Files\Google\Chrome\Application\chrome.exe' "--user-data-dir=`"$temp\kbitda-chrome`" --no-first-run --no-default-browser-check --new-window `"$page`""
  Start-Sleep 3
  if (-not ([W]::Title()).StartsWith('kbitda|')) { $results += "front is not the page: $([W]::Title())"; break }
  if (([W]::Hangul()) -eq 0) { [W]::Key(0x15) }
  $results += "hangul=$([W]::Hangul())"
  foreach ($vk in 0x47,0x49,0x54) { [W]::Key([byte]$vk) }
  Start-Sleep 1.2
  $results += "run $run typed: $([W]::Title())"
  [W]::Key(0x20); Start-Sleep 0.8
  $results += "run $run after space: $([W]::Title())"
  [System.Windows.Forms.SendKeys]::SendWait('^w'); Start-Sleep 1
}
$results
Get-Content "$env:LOCALAPPDATA\KeyboardItda\log.txt" -Tail 20
