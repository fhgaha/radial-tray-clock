package main

import "core:math"
import "core:mem"
import win "core:sys/windows"
import "core:time"

foreign import gdi32 "system:gdi32.lib"
foreign import user32 "system:user32.lib"

@(default_calling_convention = "system")
foreign gdi32 {
	MoveToEx :: proc(hdc: win.HDC, x: i32, y: i32, lppt: ^win.POINT) -> win.BOOL ---
	LineTo :: proc(hdc: win.HDC, x: i32, y: i32) -> win.BOOL ---
}

@(default_calling_convention = "system")
foreign user32 {
	GetClassNameW :: proc(hWnd: win.HWND, lpClassName: [^]u16, nMaxCount: i32) -> i32 ---
}

WM_TRAYICON :: win.WM_APP + 1
ID_TRAY_ICON :: 1
ID_MENU_EXIT :: 1001
TIMER_MAIN :: 1

POPUP_SIZE :: 240
GAP :: 6

nid: win.NOTIFYICONDATAW
popup_hwnd: win.HWND
attached_to_flyout: bool = false
last_sec: int = -1
win10_clock_flyout_rect: win.RECT

main :: proc() {
	hInstance := win.HINSTANCE(win.GetModuleHandleW(nil))

	// 1. Скрытое окно для иконки в трее
	tray_class: cstring16 = win.L("RadialClockTrayClass")
	wc_tray := win.WNDCLASSEXW {
		cbSize        = size_of(win.WNDCLASSEXW),
		lpfnWndProc   = tray_wnd_proc,
		hInstance     = hInstance,
		lpszClassName = tray_class,
	}
	win.RegisterClassExW(&wc_tray)

	tray_hwnd := win.CreateWindowExW(
		0,
		tray_class,
		win.L("RadialClockTray"),
		0,
		0,
		0,
		0,
		0,
		nil,
		nil,
		hInstance,
		nil,
	)

	// 2. Всплывающее окно радиальных часов
	popup_class: cstring16 = win.L("RadialClockPopupClass")
	wc_popup := win.WNDCLASSEXW {
		cbSize        = size_of(win.WNDCLASSEXW),
		style         = win.CS_HREDRAW | win.CS_VREDRAW,
		lpfnWndProc   = popup_wnd_proc,
		hInstance     = hInstance,
		hCursor       = win.LoadCursorW(nil, cstring16(rawptr(win.IDC_ARROW))),
		hbrBackground = win.HBRUSH(win.GetStockObject(win.BLACK_BRUSH)),
		lpszClassName = popup_class,
	}
	win.RegisterClassExW(&wc_popup)

	popup_hwnd = win.CreateWindowExW(
		win.WS_EX_TOPMOST | win.WS_EX_TOOLWINDOW | win.WS_EX_NOACTIVATE,
		popup_class,
		win.L("Radial Clock"),
		win.WS_POPUP | win.WS_BORDER,
		0,
		0,
		POPUP_SIZE,
		POPUP_SIZE,
		nil,
		nil,
		hInstance,
		nil,
	)

	// Иконка в трее
	nid.cbSize = size_of(win.NOTIFYICONDATAW)
	nid.hWnd = tray_hwnd
	nid.uID = ID_TRAY_ICON
	nid.uFlags = win.NIF_ICON | win.NIF_MESSAGE | win.NIF_TIP
	nid.uCallbackMessage = WM_TRAYICON
	nid.hIcon = win.LoadIconW(nil, cstring16(rawptr(win.IDI_APPLICATION)))

	tip: cstring16 = win.L("Radial Clock (MSK)")
	mem.copy(&nid.szTip[0], rawptr(tip), 19 * size_of(u16))
	win.Shell_NotifyIconW(win.NIM_ADD, &nid)

	// Один общий таймер на 50 мс: проверяет календарь и обновляет секунды без рассинхрона
	win.SetTimer(popup_hwnd, TIMER_MAIN, 50, nil)

	msg: win.MSG
	for win.GetMessageW(&msg, nil, 0, 0) > 0 {
		win.TranslateMessage(&msg)
		win.DispatchMessageW(&msg)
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

sync_with_win10_clock :: proc "system" () {
	fg := win.GetForegroundWindow()

	rect, focused := is_win10_clock_flyout_focused(fg)
	if focused {
		win10_clock_flyout_rect = rect
		flyout_w := rect.right - rect.left

		x := rect.left
		y := rect.top - POPUP_SIZE
		if y < 0 {
			y = 0
		}

		if !attached_to_flyout {
			win.SetWindowPos(
				popup_hwnd,
				win.HWND_TOPMOST,
				x,
				y,
				flyout_w,
				POPUP_SIZE,
				win.SWP_SHOWWINDOW | win.SWP_NOACTIVATE,
			)
			win.InvalidateRect(popup_hwnd, nil, true)
			attached_to_flyout = true
		} else {
			win.SetWindowPos(
				popup_hwnd,
				win.HWND_TOPMOST,
				x,
				y,
				flyout_w,
				POPUP_SIZE,
				win.SWP_NOSIZE | win.SWP_NOACTIVATE,
			)
		}
	} else if attached_to_flyout {
		win.ShowWindow(popup_hwnd, win.SW_HIDE)
		attached_to_flyout = false
	}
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
			if win.IsWindowVisible(hwnd) {
				_, _, s := time.clock_from_time(time.now())
				if s != last_sec {
					last_sec = s
					win.InvalidateRect(hwnd, nil, false)
				}
			}
		}
		return 0

	case win.WM_PAINT:
		ps: win.PAINTSTRUCT
		hdc := win.BeginPaint(hwnd, &ps)
		draw_radial_clock(hdc)
		win.EndPaint(hwnd, &ps)
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wParam, lParam)
}

draw_radial_clock :: proc "system" (hdc: win.HDC) {
	flyout_w := win10_clock_flyout_rect.right - win10_clock_flyout_rect.left
	if flyout_w <= 0 {
		flyout_w = POPUP_SIZE
	}

	bg_brush := win.CreateSolidBrush(win.RGB(32, 32, 32))
	defer win.DeleteObject(win.HGDIOBJ(bg_brush))
	rect := win.RECT{0, 0, flyout_w, POPUP_SIZE}
	win.FillRect(hdc, &rect, bg_brush)

	cx := i32(flyout_w / 2)
	cy := i32(POPUP_SIZE / 2)
	radius := f64(POPUP_SIZE / 2 - 20)

	ring_pen := win.CreatePen(win.PS_SOLID, 2, win.RGB(90, 90, 90))
	old_pen := win.SelectObject(hdc, win.HGDIOBJ(ring_pen))
	old_brush := win.SelectObject(hdc, win.GetStockObject(win.NULL_BRUSH))
	win.Ellipse(hdc, cx - i32(radius), cy - i32(radius), cx + i32(radius), cy + i32(radius))
	win.SelectObject(hdc, old_brush)
	win.SelectObject(hdc, old_pen)
	win.DeleteObject(win.HGDIOBJ(ring_pen))

	for i in 0 ..< 12 {
		angle := f64(i) * (math.PI / 6.0) - (math.PI / 2.0)
		x1 := cx + i32(math.cos(angle) * (radius - 10))
		y1 := cy + i32(math.sin(angle) * (radius - 10))
		x2 := cx + i32(math.cos(angle) * radius)
		y2 := cy + i32(math.sin(angle) * radius)
		draw_hand(hdc, x1, y1, x2, y2, 2, win.RGB(180, 180, 180))
	}

	now_msk := time.time_add(time.now(), 3 * time.Hour)
	h, m, s := time.clock_from_time(now_msk)

	sec_angle := f64(s) * (math.PI / 30.0) - (math.PI / 2.0)
	min_angle := (f64(m) + f64(s) / 60.0) * (math.PI / 30.0) - (math.PI / 2.0)
	hour_angle := (f64(h % 12) + f64(m) / 60.0) * (math.PI / 6.0) - (math.PI / 2.0)

	draw_hand(
		hdc,
		cx,
		cy,
		cx + i32(math.cos(hour_angle) * (radius * 0.50)),
		cy + i32(math.sin(hour_angle) * (radius * 0.50)),
		4,
		win.RGB(255, 255, 255),
	)
	draw_hand(
		hdc,
		cx,
		cy,
		cx + i32(math.cos(min_angle) * (radius * 0.75)),
		cy + i32(math.sin(min_angle) * (radius * 0.75)),
		3,
		win.RGB(220, 220, 220),
	)
	draw_hand(
		hdc,
		cx,
		cy,
		cx + i32(math.cos(sec_angle) * (radius * 0.85)),
		cy + i32(math.sin(sec_angle) * (radius * 0.85)),
		1,
		win.RGB(0, 150, 255),
	)
}

draw_hand :: proc "system" (hdc: win.HDC, x1, y1, x2, y2: i32, width: i32, color: win.COLORREF) {
	pen := win.CreatePen(win.PS_SOLID, width, color)
	old := win.SelectObject(hdc, win.HGDIOBJ(pen))
	MoveToEx(hdc, x1, y1, nil)
	LineTo(hdc, x2, y2)
	win.SelectObject(hdc, old)
	win.DeleteObject(win.HGDIOBJ(pen))
}
