package main

import "core:math"
import "core:mem"
import win "core:sys/windows"
import "core:time"

foreign import gdi32 "system:gdi32.lib"
foreign import user32 "system:user32.lib"
foreign import gdiplus "system:gdiplus.lib"
foreign import advapi32 "system:advapi32.lib"

BITMAPINFOHEADER :: struct {
	biSize:          u32,
	biWidth:         i32,
	biHeight:        i32,
	biPlanes:        u16,
	biBitCount:      u16,
	biCompression:   u32,
	biSizeImage:     u32,
	biXPelsPerMeter: i32,
	biYPelsPerMeter: i32,
	biClrUsed:       u32,
	biClrImportant:  u32,
}

BITMAPINFO :: struct {
	bmiHeader: BITMAPINFOHEADER,
	bmiColors: [1]u32,
}

BLENDFUNCTION :: struct {
	BlendOp:             u8,
	BlendFlags:          u8,
	SourceConstantAlpha: u8,
	AlphaFormat:         u8,
}

@(default_calling_convention = "system")
foreign gdi32 {
	CreateCompatibleDC :: proc(hdc: win.HDC) -> win.HDC ---
	CreateDIBSection :: proc(hdc: win.HDC, pbmi: ^BITMAPINFO, usage: u32, ppvBits: ^rawptr, hSection: win.HANDLE, offset: u32) -> win.HBITMAP ---
	DeleteDC :: proc(hdc: win.HDC) -> win.BOOL ---
}

@(default_calling_convention = "system")
foreign user32 {
	GetClassNameW :: proc(hWnd: win.HWND, lpClassName: [^]u16, nMaxCount: i32) -> i32 ---
	UpdateLayeredWindow :: proc(hWnd: win.HWND, hdcDst: win.HDC, pptDst: ^win.POINT, psize: ^win.SIZE, hdcSrc: win.HDC, pptSrc: ^win.POINT, crKey: win.COLORREF, pblend: ^BLENDFUNCTION, dwFlags: u32) -> win.BOOL ---
	CreateIconFromResourceEx :: proc(presbits: [^]u8, dwResSize: u32, fIcon: win.BOOL, dwVer: u32, cxDesired: i32, cyDesired: i32, Flags: u32) -> win.HICON ---
	LookupIconIdFromDirectoryEx :: proc(presbits: [^]u8, fIcon: win.BOOL, cxDesired: i32, cyDesired: i32, Flags: u32) -> i32 ---
}

// GDI+ bindings
GpGraphics :: distinct rawptr
GpPen :: distinct rawptr
GpStatus :: i32
ARGB :: u32
GpBrush :: distinct rawptr

GdiplusStartupInput :: struct {
	GdiplusVersion:           u32,
	DebugEventCallback:       rawptr,
	SuppressBackgroundThread: win.BOOL,
	SuppressExternalCodecs:   win.BOOL,
}

@(default_calling_convention = "system")
foreign gdiplus {
	GdiplusStartup :: proc(token: ^uintptr, input: ^GdiplusStartupInput, output: rawptr) -> GpStatus ---
	GdiplusShutdown :: proc(token: uintptr) ---
	GdipCreateFromHDC :: proc(hdc: win.HDC, graphics: ^GpGraphics) -> GpStatus ---
	GdipDeleteGraphics :: proc(graphics: GpGraphics) -> GpStatus ---
	GdipGraphicsClear :: proc(graphics: GpGraphics, color: ARGB) -> GpStatus ---
	GdipSetSmoothingMode :: proc(graphics: GpGraphics, smoothingMode: i32) -> GpStatus ---
	GdipCreatePen1 :: proc(color: ARGB, width: f32, unit: i32, pen: ^GpPen) -> GpStatus ---
	GdipDeletePen :: proc(pen: GpPen) -> GpStatus ---
	GdipCreateSolidFill :: proc(color: ARGB, brush: ^GpBrush) -> GpStatus ---
	GdipDeleteBrush :: proc(brush: GpBrush) -> GpStatus ---
	GdipFillRectangle :: proc(graphics: GpGraphics, brush: GpBrush, x: f32, y: f32, width: f32, height: f32) -> GpStatus ---
	GdipDrawEllipse :: proc(graphics: GpGraphics, pen: GpPen, x: f32, y: f32, width: f32, height: f32) -> GpStatus ---
	GdipDrawLine :: proc(graphics: GpGraphics, pen: GpPen, x1: f32, y1: f32, x2: f32, y2: f32) -> GpStatus ---
}


@(default_calling_convention = "system")
foreign advapi32 {
	RegQueryValueExW :: proc(hKey: win.HKEY, lpValueName: cstring16, lpReserved: ^u32, lpType: ^u32, lpData: ^win.BYTE, lpcbData: ^u32) -> i32 ---
}

// Windows 10 Acrylic structs
ACCENT_POLICY :: struct {
	AccentState:   u32,
	AccentFlags:   u32,
	GradientColor: u32,
	AnimationId:   u32,
}

WINDOWCOMPOSITIONATTRIBDATA :: struct {
	Attrib: u32,
	pvData: rawptr,
	cbData: uint,
}

colors := struct {
	bg_light, bg_dark, outer_dial_ring, hour_ticks, hand, seconds_hand: ARGB,
} {
	bg_light        = argb(255, 242, 242, 242),
	bg_dark         = argb(255, 32, 32, 32),
	outer_dial_ring = argb(255, 110, 110, 110),
	hour_ticks      = argb(255, 190, 190, 190),
	hand            = argb(255, 255, 255, 255),
}

last_is_light: bool

ICON_BLACK_BYTES :: #load("assets/tray_icon_black.ico")
ICON_WHITE_BYTES :: #load("assets/tray_icon_white.ico")

SetWindowCompositionAttributeProc :: #type proc "system" (
	hwnd: win.HWND,
	data: ^WINDOWCOMPOSITIONATTRIBDATA,
) -> win.BOOL

WM_TRAYICON :: win.WM_APP + 1
ID_TRAY_ICON :: 1
ID_MENU_EXIT :: 1001
TIMER_MAIN :: 1
POPUP_SIZE :: 240
GAP :: 0

nid: win.NOTIFYICONDATAW
popup_hwnd: win.HWND
attached_to_flyout: bool = false
last_sec: int = -1
win10_clock_flyout_rect: win.RECT
gdip_token: uintptr

main :: proc() {
	init_gpiplus()
	defer GdiplusShutdown(gdip_token)

	instance := win.HINSTANCE(win.GetModuleHandleW(nil))
	tray_hwnd := create_tray_window(instance)
	popup_hwnd = create_clock_popup(instance)

	enable_win10_acrylic(popup_hwnd)
	add_tray_icon(tray_hwnd)
	win.SetTimer(popup_hwnd, TIMER_MAIN, 50, nil)

	run_message_loop()
}

init_gpiplus :: proc() {
	input := GdiplusStartupInput {
		GdiplusVersion = 1,
	}
	GdiplusStartup(&gdip_token, &input, nil)
}

create_tray_window :: proc(instance: win.HINSTANCE) -> win.HWND {
	class_name: cstring16 = win.L("RadialClockTrayClass")
	wc := win.WNDCLASSEXW {
		cbSize        = size_of(win.WNDCLASSEXW),
		lpfnWndProc   = tray_wnd_proc,
		hInstance     = instance,
		lpszClassName = class_name,
	}
	win.RegisterClassExW(&wc)

	return win.CreateWindowExW(
		0,
		class_name,
		win.L("RadialClockTray"),
		0,
		0,
		0,
		0,
		0,
		nil,
		nil,
		instance,
		nil,
	)
}

create_clock_popup :: proc(instance: win.HINSTANCE) -> win.HWND {
	class_name: cstring16 = win.L("RadialClockPopupClass")
	wc := win.WNDCLASSEXW {
		cbSize        = size_of(win.WNDCLASSEXW),
		lpfnWndProc   = popup_wnd_proc,
		hInstance     = instance,
		hCursor       = win.LoadCursorW(nil, cstring16(rawptr(win.IDC_ARROW))),
		lpszClassName = class_name,
	}
	win.RegisterClassExW(&wc)

	ex_style := win.WS_EX_LAYERED | win.WS_EX_TOPMOST | win.WS_EX_TOOLWINDOW | win.WS_EX_NOACTIVATE
	return win.CreateWindowExW(
		ex_style,
		class_name,
		win.L("Radial Clock"),
		win.WS_POPUP,
		0,
		0,
		POPUP_SIZE,
		POPUP_SIZE,
		nil,
		nil,
		instance,
		nil,
	)
}

enable_win10_acrylic :: proc "system" (hwnd: win.HWND) {
	user32_mod := win.GetModuleHandleW(win.L("user32.dll"))
	if user32_mod == nil {
		return
	}
	fn_ptr := win.GetProcAddress(user32_mod, "SetWindowCompositionAttribute")
	if fn_ptr == nil {
		return
	}
	set_wca := SetWindowCompositionAttributeProc(fn_ptr)

	accent := ACCENT_POLICY {
		AccentState   = 3, // ACCENT_ENABLE_BLURBEHIND — работает с попиксельной альфой GDI+
		AccentFlags   = 0x20 | 0x40 | 0x80 | 0x100,
		GradientColor = 0,
	}
	data := WINDOWCOMPOSITIONATTRIBDATA {
		Attrib = 19,
		pvData = &accent,
		cbData = size_of(ACCENT_POLICY),
	}
	set_wca(hwnd, &data)
}

get_tray_icon :: proc "system" (is_light: bool) -> win.HICON {
	ico_bytes := is_light ? ICON_BLACK_BYTES : ICON_WHITE_BYTES
	icon := load_embedded_ico(ico_bytes, 32)
	if icon == nil {
		icon = win.LoadIconW(nil, cstring16(rawptr(win.IDI_APPLICATION)))
	}
	return icon
}

add_tray_icon :: proc(tray_hwnd: win.HWND) {
	_, _, _, is_light := get_windows_theme()
	last_is_light = is_light

	nid = win.NOTIFYICONDATAW {
		cbSize           = size_of(win.NOTIFYICONDATAW),
		hWnd             = tray_hwnd,
		uID              = ID_TRAY_ICON,
		uFlags           = win.NIF_ICON | win.NIF_MESSAGE | win.NIF_TIP,
		uCallbackMessage = WM_TRAYICON,
		hIcon            = get_tray_icon(is_light),
	}
	tip := win.L("Radial Clock (MSK)")
	mem.copy(&nid.szTip[0], rawptr(tip), 19 * size_of(u16))
	win.Shell_NotifyIconW(win.NIM_ADD, &nid)
}

run_message_loop :: proc() {
	msg: win.MSG
	for win.GetMessageW(&msg, nil, 0, 0) > 0 {
		win.TranslateMessage(&msg)
		win.DispatchMessageW(&msg)
	}
}

sync_with_win10_clock :: proc "system" () {
	fg := win.GetForegroundWindow()

	rect, focused := is_win10_clock_flyout_focused(fg)
	if focused {
		win10_clock_flyout_rect = rect
		flyout_w := rect.right - rect.left

		x := rect.left
		y := rect.top - POPUP_SIZE - GAP
		if y < 0 {
			y = 0
		}

		if !attached_to_flyout {
			render_layered_clock(x, y, flyout_w, POPUP_SIZE)
			win.SetWindowPos(
				popup_hwnd,
				win.HWND_TOPMOST,
				x,
				y,
				flyout_w,
				POPUP_SIZE,
				win.SWP_SHOWWINDOW | win.SWP_NOACTIVATE,
			)
			attached_to_flyout = true
		} else {
			render_layered_clock(x, y, flyout_w, POPUP_SIZE)
			win.SetWindowPos(
				popup_hwnd,
				win.HWND_TOPMOST,
				x,
				y,
				flyout_w,
				POPUP_SIZE,
				win.SWP_NOACTIVATE,
			)
		}
	} else if attached_to_flyout {
		win.ShowWindow(popup_hwnd, win.SW_HIDE)
		attached_to_flyout = false
	}
}

is_win10_clock_flyout_focused :: proc "system" (
	hwnd: win.HWND,
) -> (
	rect: win.RECT,
	focused: bool,
) {
	if hwnd == nil || hwnd == popup_hwnd {
		return
	}

	class_buf: [128]u16
	class_len := GetClassNameW(hwnd, &class_buf[0], 128)
	if class_len <= 0 {
		return
	}

	is_uwp_flyout :=
		utf16_equals(&class_buf[0], class_len, "Windows.UI.Core.CoreWindow") ||
		utf16_equals(&class_buf[0], class_len, "ApplicationFrameWindow") ||
		utf16_equals(&class_buf[0], class_len, "ClockFlyoutWindow")

	if !is_uwp_flyout {
		return
	}

	win.GetWindowRect(hwnd, &rect)
	w := rect.right - rect.left
	h := rect.bottom - rect.top

	work_area: win.RECT
	win.SystemParametersInfoW(win.SPI_GETWORKAREA, 0, &work_area, 0)

	near_right := math.abs(rect.right - work_area.right) <= 20
	near_bottom := math.abs(rect.bottom - work_area.bottom) <= 20
	valid_size := w >= 300 && w <= 500 && h >= 300 && h <= 850

	focused = near_right && near_bottom && valid_size
	return
}

tray_wnd_proc :: proc "system" (
	hwnd: win.HWND,
	msg: win.UINT,
	wParam: win.WPARAM,
	lParam: win.LPARAM,
) -> win.LRESULT {
	switch msg {
	case WM_TRAYICON:
		switch win.LOWORD(u32(lParam)) {
		case win.WM_RBUTTONUP:
			pt: win.POINT
			win.GetCursorPos(&pt)
			hMenu := win.CreatePopupMenu()
			defer win.DestroyMenu(hMenu)
			win.AppendMenuW(hMenu, win.MF_STRING, ID_MENU_EXIT, win.L("Exit"))
			win.SetForegroundWindow(hwnd)
			win.TrackPopupMenu(
				hMenu,
				win.TPM_BOTTOMALIGN | win.TPM_LEFTALIGN,
				pt.x,
				pt.y,
				0,
				hwnd,
				nil,
			)
		}
		return 0

	case win.WM_COMMAND:
		if win.LOWORD(u32(wParam)) == ID_MENU_EXIT {
			win.DestroyWindow(hwnd)
		}
		return 0

	case win.WM_DESTROY:
		win.Shell_NotifyIconW(win.NIM_DELETE, &nid)
		win.PostQuitMessage(0)
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wParam, lParam)
}

popup_wnd_proc :: proc "system" (
	hwnd: win.HWND,
	msg: win.UINT,
	wParam: win.WPARAM,
	lParam: win.LPARAM,
) -> win.LRESULT {
	switch msg {
	case win.WM_TIMER:
		if wParam == TIMER_MAIN {
			sync_with_win10_clock()
			if attached_to_flyout {
				_, _, s := time.clock_from_time(time.now())
				if s != last_sec {
					last_sec = s
					flyout_w := win10_clock_flyout_rect.right - win10_clock_flyout_rect.left
					x := win10_clock_flyout_rect.left
					y := max(i32(0), win10_clock_flyout_rect.top - POPUP_SIZE - GAP)
					render_layered_clock(x, y, flyout_w, POPUP_SIZE)
				}
			}
		}
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wParam, lParam)
}

argb :: proc "system" (a, r, g, b: u8) -> ARGB {
	return (ARGB(a) << 24) | (ARGB(r) << 16) | (ARGB(g) << 8) | ARGB(b)
}

render_layered_clock :: proc "system" (x, y, w, h: i32) {
	if w <= 0 || h <= 0 {
		return
	}

	screen_dc := win.GetDC(nil)
	defer win.ReleaseDC(nil, screen_dc)

	mem_dc := CreateCompatibleDC(screen_dc)
	defer DeleteDC(mem_dc)

	bmi := BITMAPINFO {
		bmiHeader = BITMAPINFOHEADER {
			biSize        = size_of(BITMAPINFOHEADER),
			biWidth       = w,
			biHeight      = -h, // top-down DIB
			biPlanes      = 1,
			biBitCount    = 32,
			biCompression = 0, // BI_RGB
		},
	}

	bits: rawptr
	dib := CreateDIBSection(mem_dc, &bmi, 0, &bits, nil, 0)
	if dib == nil {
		return
	}
	defer win.DeleteObject(win.HGDIOBJ(dib))
	old_bmp := win.SelectObject(mem_dc, win.HGDIOBJ(dib))
	defer win.SelectObject(mem_dc, old_bmp)
	gfx: GpGraphics
	GdipCreateFromHDC(mem_dc, &gfx)
	defer GdipDeleteGraphics(gfx)
	GdipSetSmoothingMode(gfx, 4) // SmoothingModeAntiAlias

	acc_r, acc_g, acc_b, is_light := get_windows_theme()

	if is_light != last_is_light {
		last_is_light = is_light
		if nid.hIcon != nil {
			win.DestroyIcon(nid.hIcon)
		}
		nid.hIcon = get_tray_icon(is_light)
		win.Shell_NotifyIconW(win.NIM_MODIFY, &nid)
	}

	colors.seconds_hand = argb(255, acc_r, acc_g, acc_b)
	bg_color := is_light ? colors.bg_light : colors.bg_dark
	// 1. Вся область очищается с альфой 1 — здесь будет размытый контур Acrylic
	GdipGraphicsClear(gfx, bg_color)

	// 2. Внутренняя область заливается сплошным чёрным (alpha = 255)
	OUTLINE_W :: f32(1.0) // Толщина размытой рамки вокруг прямоугольника
	inner_brush: GpBrush
	GdipCreateSolidFill(bg_color, &inner_brush)
	GdipFillRectangle(
		gfx,
		inner_brush,
		OUTLINE_W,
		OUTLINE_W,
		f32(w) - OUTLINE_W * 2.0,
		f32(h) - OUTLINE_W * 2.0,
	)
	GdipDeleteBrush(inner_brush)

	// Subtle border & divider matching Windows 10 flyout
	// border_pen: GpPen
	// GdipCreatePen1(colors.outline, 1.0, 2, &border_pen)
	// GdipDrawLine(gfx, border_pen, 0, 0, f32(w), 0)
	// GdipDrawLine(gfx, border_pen, 0, 0, 0, f32(h))
	// GdipDrawLine(gfx, border_pen, f32(w), 0, f32(w), f32(h))
	// GdipDrawLine(gfx, border_pen, 0, f32(h), f32(w), f32(h))
	// GdipDeletePen(border_pen)

	// Outer dial ring
	cx := f32(w) / 2.0
	cy := f32(h) / 2.0
	radius := f32(h) / 2.0 - 22.0
	ring_pen: GpPen
	GdipCreatePen1(colors.outer_dial_ring, 3, 2, &ring_pen)
	GdipDrawEllipse(gfx, ring_pen, cx - radius, cy - radius, radius * 2.0, radius * 2.0)
	GdipDeletePen(ring_pen)

	// Hour ticks
	tick_pen: GpPen
	GdipCreatePen1(colors.hour_ticks, 1.8, 2, &tick_pen)
	for i in 0 ..< 12 {
		angle := f64(i) * (math.PI / 6.0) - (math.PI / 2.0)
		x1 := cx + f32(math.cos(angle)) * (radius - 10.0)
		y1 := cy + f32(math.sin(angle)) * (radius - 10.0)
		x2 := cx + f32(math.cos(angle)) * radius
		y2 := cy + f32(math.sin(angle)) * radius
		GdipDrawLine(gfx, tick_pen, x1, y1, x2, y2)
	}
	GdipDeletePen(tick_pen)

	// Moscow Time (UTC+3)
	now_msk := time.time_add(time.now(), 3 * time.Hour)
	hr, mn, sc := time.clock_from_time(now_msk)
	sec_angle := f64(sc) * (math.PI / 30.0) - (math.PI / 2.0)
	min_angle := (f64(mn) + f64(sc) / 60.0) * (math.PI / 30.0) - (math.PI / 2.0)
	hour_angle := (f64(hr % 12) + f64(mn) / 60.0) * (math.PI / 6.0) - (math.PI / 2.0)

	// Hands
	draw_gp_hand(
		gfx,
		cx,
		cy,
		cx + f32(math.cos(hour_angle)) * (radius * 0.50),
		cy + f32(math.sin(hour_angle)) * (radius * 0.50),
		3.5,
		colors.hand,
	)
	draw_gp_hand(
		gfx,
		cx,
		cy,
		cx + f32(math.cos(min_angle)) * (radius * 0.75),
		cy + f32(math.sin(min_angle)) * (radius * 0.75),
		2.5,
		colors.hand,
	)
	draw_gp_hand(
		gfx,
		cx,
		cy,
		cx + f32(math.cos(sec_angle)) * (radius * 0.85),
		cy + f32(math.sin(sec_angle)) * (radius * 0.85),
		1.5,
		argb(255, acc_r, acc_g, acc_b),
	)

	pt_dst := win.POINT{x, y}
	sz := win.SIZE{w, h}
	pt_src := win.POINT{0, 0}
	blend := BLENDFUNCTION {
		BlendOp             = 0, // AC_SRC_OVER
		BlendFlags          = 0,
		SourceConstantAlpha = 255,
		AlphaFormat         = 1, // AC_SRC_ALPHA
	}
	UpdateLayeredWindow(popup_hwnd, screen_dc, &pt_dst, &sz, mem_dc, &pt_src, 0, &blend, 2) // ULW_ALPHA = 2
}

draw_gp_hand :: proc "system" (gfx: GpGraphics, x1, y1, x2, y2, width: f32, color: ARGB) {
	pen: GpPen
	GdipCreatePen1(color, width, 2, &pen)
	GdipDrawLine(gfx, pen, x1, y1, x2, y2)
	GdipDeletePen(pen)
}

get_windows_theme :: proc "system" () -> (accent_r, accent_g, accent_b: u8, is_light: bool) {
	// Значения по умолчанию (синий акцент и тёмная тема)
	accent_r, accent_g, accent_b = 0, 150, 255
	is_light = false
	open_status, query_status: i32

	// 1. Читаем основной акцентный цвет Windows (AccentColor в формате AABBGGRR)
	dwm_key: win.HKEY
	open_status = win.RegOpenKeyExW(
		win.HKEY_CURRENT_USER,
		win.L("Software\\Microsoft\\Windows\\DWM"),
		0,
		win.KEY_READ,
		&dwm_key,
	)
	if open_status == i32(win.ERROR_SUCCESS) {
		defer win.RegCloseKey(dwm_key)
		color_val: u32
		data_size: u32 = size_of(u32)
		query_status := RegQueryValueExW(
			dwm_key,
			win.L("AccentColor"),
			nil,
			nil,
			(^win.BYTE)(&color_val),
			&data_size,
		)
		if query_status == i32(win.ERROR_SUCCESS) {
			accent_r = u8(color_val & 0xFF)
			accent_g = u8((color_val >> 8) & 0xFF)
			accent_b = u8((color_val >> 16) & 0xFF)
		}
	}

	// 2. Проверяем, светлая или тёмная тема системы (SystemUsesLightTheme: 1 = светлая, 0 = тёмная)
	pers_key: win.HKEY
	open_status = win.RegOpenKeyExW(
		win.HKEY_CURRENT_USER,
		win.L("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"),
		0,
		win.KEY_READ,
		&pers_key,
	)
	if open_status == i32(win.ERROR_SUCCESS) {
		defer win.RegCloseKey(pers_key)
		light_val: u32
		data_size: u32 = size_of(u32)
		query_status := RegQueryValueExW(
			pers_key,
			win.L("SystemUsesLightTheme"),
			nil,
			nil,
			(^win.BYTE)(&light_val),
			&data_size,
		)
		if query_status == i32(win.ERROR_SUCCESS) {
			is_light = (light_val != 0)
		}
	}

	return
}

utf16_equals :: proc "system" (buf: [^]u16, buf_len: i32, target: string) -> bool {
	if int(buf_len) != len(target) {
		return false
	}
	for i in 0 ..< buf_len {
		if buf[i] != u16(target[i]) {
			return false
		}
	}
	return true
}

load_embedded_ico :: proc "system" (ico_data: []u8, size: i32) -> win.HICON {
	ptr := raw_data(ico_data)
	offset := LookupIconIdFromDirectoryEx(ptr, true, size, size, 0)
	if offset <= 0 {
		return nil
	}
	res_ptr := ([^]u8)(uintptr(ptr) + uintptr(offset))
	res_size := u32(len(ico_data) - int(offset))
	return CreateIconFromResourceEx(res_ptr, res_size, true, 0x00030000, size, size, 0)
}
