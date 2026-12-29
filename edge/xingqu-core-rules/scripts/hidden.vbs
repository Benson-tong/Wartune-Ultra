' Runs a PowerShell script with no visible window (works even when Windows
' Terminal is the default terminal, which ignores -WindowStyle Hidden).
' Usage: wscript.exe hidden.vbs <script.ps1> [arguments...]
Set sh = CreateObject("WScript.Shell")
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File"
For Each a In WScript.Arguments
  cmd = cmd & " """ & Replace(a, """", "\""") & """"
Next
WScript.Quit sh.Run(cmd, 0, True)
