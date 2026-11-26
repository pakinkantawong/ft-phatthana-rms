{{flutter_js}}
{{flutter_build_config}}

// ใช้พื้นที่ที่มองเห็นจริงเมื่อเปิดแป้นพิมพ์หรือหมุนโทรศัพท์
function fitVisibleViewport() {
  const viewport = window.visualViewport;
  if (!viewport || viewport.scale === 1) {
    document.documentElement.style.setProperty('--app-height', `${viewport?.height ?? window.innerHeight}px`);
  }
}
fitVisibleViewport();
window.visualViewport?.addEventListener('resize', fitVisibleViewport);
window.addEventListener('resize', fitVisibleViewport);
window.addEventListener('flutter-first-frame', () => {
  document.getElementById('loading')?.remove();
}, { once: true });

// hostElement ทำให้ Flutter ไม่เขียน viewport ทับพื้นที่ปลอดภัยของ iPhone
_flutter.loader.load({ config: { hostElement: document.getElementById('flutter-host') } });
