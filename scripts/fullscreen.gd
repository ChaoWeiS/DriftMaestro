class_name Fullscreen
extends Node
## Full screen for the TV (and the PC client): a small button in the bottom-right corner and the
## F key. In the browser, full screen is only allowed straight from a click or key press, which
## the game only sees a frame later, so the button and the key are handled by the page itself.
## The button fades when the mouse rests and comes back when it moves. Elsewhere (a desktop
## build) F / F11 toggle the window.

const JS := """
(function () {
  if (window.dmFullscreen) return;
  window.dmFullscreen = true;
  window.dmTyping = false;
  var d = document, b = d.createElement('button');
  var on = '<svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="white" stroke-width="2.4" stroke-linecap="round"><path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/></svg>';
  var off = '<svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="white" stroke-width="2.4" stroke-linecap="round"><path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/></svg>';
  b.id = 'dmfs';
  b.title = 'Full screen (F)';
  b.style.cssText = 'position:fixed;right:14px;bottom:14px;z-index:20;width:48px;height:48px;padding:11px;' +
    'border:0;border-radius:12px;background:rgba(0,0,0,.5);cursor:pointer;transition:opacity .5s;line-height:0';
  var full = function () { return !!(d.fullscreenElement || d.webkitFullscreenElement); };
  var can = !!(d.documentElement.requestFullscreen || d.documentElement.webkitRequestFullscreen);
  if (!can) return;                                  // e.g. iPhone Safari: no full screen for pages
  var show = function () { b.innerHTML = full() ? off : on; b.title = full() ? 'Leave full screen (F)' : 'Full screen (F)'; };
  var toggle = function () {
    try {
      if (full()) (d.exitFullscreen || d.webkitExitFullscreen).call(d);
      else { var e = d.documentElement; (e.requestFullscreen || e.webkitRequestFullscreen).call(e); }
    } catch (err) {}
  };
  b.addEventListener('click', function (e) {
    e.stopPropagation(); toggle();
    var c = d.querySelector('canvas'); if (c) c.focus();      // keys back to the game
  });
  d.addEventListener('keydown', function (e) {
    if ((e.key === 'f' || e.key === 'F') && !e.repeat && !e.ctrlKey && !e.metaKey && !e.altKey && !window.dmTyping) toggle();
  });
  d.addEventListener('fullscreenchange', show);
  d.addEventListener('webkitfullscreenchange', show);
  var timer = 0;
  var wake = function () {
    b.style.opacity = '1'; b.style.pointerEvents = 'auto';
    clearTimeout(timer);
    timer = setTimeout(function () { b.style.opacity = '0'; b.style.pointerEvents = 'none'; }, 3000);
  };
  d.addEventListener('mousemove', wake);
  d.addEventListener('touchstart', wake);
  show(); wake();
  if (window.dmFsHidden) b.style.display = 'none';
  d.body.appendChild(b);
})();
"""


var _typing := false


## No button (a phone driving: the touch controls go full screen by themselves).
static func hide_button() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.dmFsHidden = true; var b = document.getElementById('dmfs'); if (b) b.style.display = 'none';")


func _ready() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval(JS)
	else:
		set_process(false)


func _process(_dt: float) -> void:
	# typing a name or a room code: F is a letter then, not full screen
	var c := get_viewport().gui_get_focus_owner()
	var typing := c is LineEdit or c is TextEdit
	if typing != _typing:
		_typing = typing
		JavaScriptBridge.eval("window.dmTyping = %s" % ("true" if typing else "false"))


func _unhandled_key_input(event: InputEvent) -> void:
	if OS.has_feature("web") or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var c := get_viewport().gui_get_focus_owner()
	if event.physical_keycode == KEY_F11 or (event.physical_keycode == KEY_F and not (c is LineEdit or c is TextEdit)):
		var fs := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if fs else DisplayServer.WINDOW_MODE_FULLSCREEN)
