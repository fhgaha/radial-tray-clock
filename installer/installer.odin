package installer

import "base:runtime"
import "core:os"
import "core:path/filepath"
import win "core:sys/windows"

APP_BYTES :: #load("../build/radial-tray-clock.exe")

main :: proc() {
	local_app_data := os.get_env("LOCALAPPDATA", context.temp_allocator)
	install_dir, err1 := filepath.join({local_app_data, "build"}, context.temp_allocator)
	assert(err1 == runtime.Allocator_Error.None)
	exe_path, err2 := filepath.join({install_dir, "radial-tray-clock.exe"}, context.temp_allocator)
	assert(err2 == runtime.Allocator_Error.None)

	// 1. Create folder & extract embedded binary
	os.make_directory(install_dir)
	err := os.write_entire_file(exe_path, APP_BYTES)
	if err != os.ERROR_NONE {
		win.MessageBoxW(
			nil,
			win.L("Failed to write executable. Close Radial Tray Clock first."),
			win.L("Installer Error"),
			win.MB_OK | win.MB_ICONERROR,
		)
		return
	}

	// 2. Register in Windows Startup (HKCU\Software\Microsoft\Windows\CurrentVersion\Run)
	hkey: win.HKEY
	run_key: cstring16 = win.L("Software\\Microsoft\\Windows\\CurrentVersion\\Run")
	if win.RegOpenKeyExW(win.HKEY_CURRENT_USER, run_key, 0, win.KEY_SET_VALUE, &hkey) == 0 {
		defer win.RegCloseKey(hkey)
		exe_w := win.utf8_to_wstring(exe_path, context.temp_allocator)
		// Count UTF-16 code units + null terminator
		u16_len := 0
		for ptr := ([^]u16)(exe_w); ptr[u16_len] != 0; u16_len += 1 {}
		byte_len := u32((u16_len + 1) * size_of(u16))
		win.RegSetValueExW(
			hkey,
			win.L("RadialTrayClock"),
			0,
			win.REG_SZ,
			(^win.BYTE)(rawptr(exe_w)),
			byte_len,
		)
	}

	// 3. Launch installed app & confirm
	exe_w := win.utf8_to_wstring(exe_path, context.temp_allocator)
	win.ShellExecuteW(nil, win.L("open"), exe_w, nil, nil, win.SW_SHOWNORMAL)
	win.MessageBoxW(
		nil,
		win.L("Radial Tray Clock installed and added to startup!"),
		win.L("Installed"),
		win.MB_OK | win.MB_ICONINFORMATION,
	)
}
