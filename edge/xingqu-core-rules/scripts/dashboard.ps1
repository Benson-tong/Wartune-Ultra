# 儀表板的資料：讀執行紀錄與排程，判斷每個項目今天的狀況、有沒有要注意的事。
# 只有資料、沒有介面；由 panel.ps1 載入（需要它先定義的 $Items、$AllKeys、$script:BrowserName）。
# 每次執行的結果來自回報最後一行「STATUS: {json}」（格式見 xingqu-core-rules「回報」）。
# 沒有那一行的舊紀錄只能看出有沒有正常結束，顯示為「已執行」。

# 每日項目。世界BOSS 一天兩場，用 @1（午場）、@2（晚場）分開。
$DashDaily = @('spirit') + $AllKeys + @('defend', 'worldboss@1', 'worldboss@2')
$DashLimitPattern = 'session limit|usage limit|rate limit'
$DashAuthPattern  = 'Failed to authenticate|OAuth session expired'
$script:DashCache = @{}

# 遊戲日從台北 05:00 起算
function Get-GameDayStart([datetime]$now) {
  $d = $now.Date.AddHours(5)
  if ($now -lt $d) { $d = $d.AddDays(-1) }
  return $d
}

function Get-DashLabel([string]$key) {
  if ($key -eq 'worldboss@1') { return '世界BOSS 午場' }
  if ($key -eq 'worldboss@2') { return '世界BOSS 晚場' }
  if ($Items.Contains($key)) { return $Items[$key].Label }
  return $key
}

function ConvertTo-DashTime($text) {
  $d = [datetime]::MinValue
  $ok = [datetime]::TryParseExact([string]$text, 'yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d)
  if ($ok) { return $d }
  return $null
}

# 今天的時間只寫 HH:mm，其他日子加上日期
function Format-DashTime($t, [datetime]$now) {
  if ($null -eq $t) { return '' }
  if ($t.Date -eq $now.Date) { return $t.ToString('HH:mm') }
  return $t.ToString('MM-dd HH:mm')
}

# 紀錄含截圖資料，可能有幾十 MB；需要的內容都在開頭與結尾，只讀這兩段。
function Read-LogEnds([string]$path, [int]$tailBytes = 524288) {
  $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite, Delete')
  try {
    $len = $fs.Length
    $n = [int][Math]::Min($len, 4096)
    $b = New-Object byte[] $n
    [void]$fs.Read($b, 0, $n)
    $head = [Text.Encoding]::UTF8.GetString($b)
    $n = [int][Math]::Min($len, $tailBytes)
    [void]$fs.Seek(-$n, 'End')
    $b = New-Object byte[] $n
    $got = 0
    while ($got -lt $n) {
      $r = $fs.Read($b, $got, $n - $got)
      if ($r -le 0) { break }
      $got += $r
    }
    return @{ Head = $head; Tail = [Text.Encoding]::UTF8.GetString($b, 0, $got) }
  } finally { $fs.Close() }
}

# attention 的每一件是一句話，或 { item, text }（這件事屬於別的項目時）
function ConvertTo-DashNotes($list) {
  foreach ($a in @($list)) {
    if ($null -eq $a) { continue }
    $item = ''; $text = [string]$a
    if ($a -isnot [string]) { $item = ([string]$a.item).Trim(); $text = [string]$a.text }
    $text = $text.Trim()
    if ($item -eq '英靈島') { $item = Get-DashLabel 'spirit' }
    if ($text) { @{ Item = $item; Text = $text } }
  }
}

# 今天看到的英靈島 X/60（X＝已完成，只增不減，取最大；同數取最早看到的）。
# 英靈島那一輪開打就結束，打完的次數要靠之後的項目看到。
function Get-SpiritSeen($runs, [datetime]$day) {
  $best = $null
  foreach ($r in $runs) {
    if ($r.Start -lt $day) { continue }
    $text = ''
    if ($r.Status -and $r.Status.spirit) { $text = [string]$r.Status.spirit }
    elseif ($r.Key -eq 'spirit') { $text = [string]$r.Progress }
    if ($text -notmatch '^\s*(\d+)\s*/\s*60\s*$') { continue }
    $n = [int]$Matches[1]
    if (-not $best -or $n -gt $best.Count) { $best = @{ Count = $n; Run = $r } }
  }
  return $best
}

# 一份紀錄 -> 結果。Outcome：
#   ok started none skip wait partial fail（來自 STATUS；started 只有英靈島用）、done（正常結束但沒有 STATUS）
#   edge paused busy killed limit auth error aborted（沒有正常做完）
function Read-RunLog($file) {
  $sig = '{0}|{1}' -f $file.Length, $file.LastWriteTimeUtc.Ticks
  $c = $script:DashCache[$file.FullName]
  if ($c -and $c.Sig -eq $sig) { return $c }
  if ($file.BaseName -notmatch '^(\d{8}-\d{6})-(.+)$') { return $null }
  $name = $Matches[2]
  $start = [datetime]::ParseExact($Matches[1], 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture)
  $key = ''
  if ($name -match '^(manual|daily|hourly)-([a-z]+)') { $key = $Matches[2] }
  elseif ($name -like 'defend-island-next*') { $key = 'defend' }
  elseif ($name -like 'mithril-patrol*') { $key = 'mithril' }
  $o = @{ Sig = $sig; Path = $file.FullName; File = $file.Name; Name = $name; Key = $key; Start = $start; End = $file.LastWriteTime
          Outcome = 'aborted'; Note = ''; Progress = ''; Attention = @(); Report = ''; Status = $null; Denied = 0; SeqStop = ''; Waiting = $false }
  try { $t = Read-LogEnds $file.FullName } catch { return $null }
  $exit = $null
  $res = $null
  foreach ($line in (($t.Head + "`n" + $t.Tail) -split "`r?`n")) {
    if ($line.StartsWith('{')) {
      $o.Waiting = $false
      # 欄位順序依 Claude Code 版本不同，不能只看開頭
      if ($line.Contains('"type":"result"')) {
        try { $j = $line | ConvertFrom-Json; if ($j.type -eq 'result') { $res = $j } } catch {}
      }
    }
    elseif ($line -match '^\[\d\d:\d\d:\d\d\] (.*)$') {
      $m = $Matches[1]
      if ($m -match '^END: exit code (-?\d+)') { $exit = [int]$Matches[1] }
      elseif ($m -like 'WAIT:*' -or $m -like 'YIELD:*') { $o.Waiting = $true }
      elseif ($m -like 'BROWSER:*' -or $m -like 'EDGE:*') { $o.Outcome = 'edge' }
      elseif ($m -like 'PAUSED*') { $o.Outcome = 'paused' }
      elseif ($m -like 'BUSY:*') { $o.Outcome = 'busy' }
      elseif ($m -like 'WATCHDOG:*') { $o.Outcome = 'killed' }
      elseif ($m -like 'ERROR:*') { $o.Outcome = 'error'; $o.Note = $m.Substring(6).Trim() }
      elseif ($m -like 'STOP:*') { $o.SeqStop = $m.Substring(5).Trim() }
    }
  }
  if ($res) {
    $o.Report = [string]$res.result
    $o.Denied = @($res.permission_denials | Where-Object { $_ }).Count
    $found = [regex]::Matches($o.Report, '(?m)^[ \t`*]*STATUS:[ \t`*]*(\{.*\})[ \t`*]*\r?$')
    if ($found.Count -gt 0) {
      $last = $found[$found.Count - 1]
      try { $o.Status = $last.Groups[1].Value | ConvertFrom-Json } catch {}
      if ($o.Status) { $o.Report = $o.Report.Remove($last.Index, $last.Length).TrimEnd() }
    }
  }
  if ($o.Outcome -eq 'aborted' -and $null -ne $exit) {
    if ($res -and $res.is_error -and $o.Report -match $DashLimitPattern) { $o.Outcome = 'limit' }
    elseif ($res -and $res.is_error -and $o.Report -match $DashAuthPattern) { $o.Outcome = 'auth' }
    elseif ($exit -ne 0 -or -not $res -or $res.is_error) { $o.Outcome = 'error'; $o.Note = "結束代碼 $exit" }
    elseif ($o.Status -and @('ok', 'started', 'none', 'skip', 'wait', 'partial', 'fail') -contains [string]$o.Status.result) { $o.Outcome = [string]$o.Status.result }
    else { $o.Outcome = 'done' }
  }
  if ($o.Status) {
    if ($o.Status.note) { $o.Note = [string]$o.Status.note }
    $o.Progress = [string]$o.Status.progress
    $o.Attention = @(ConvertTo-DashNotes $o.Status.attention)
  }
  $script:DashCache[$file.FullName] = $o
  return $o
}

# 從別處匯入的紀錄（例如舊的 Chrome 版對話），選填。格式：
#   runs     [{ key, time, when, result, progress, note, attention, report }]  key 同面板項目
#   overlays [{ log, status }]   替沒有 STATUS 行的紀錄補上狀態，或更正寫錯的狀態
#   notes    [{ id, level, item, text, report }]   顯示在「需要注意」，直到標示已處理
function Read-DashImport([string]$file) {
  $o = @{ Runs = @(); Overlays = @{}; Notes = @() }
  if (-not $file -or -not (Test-Path $file)) { return $o }
  try { $j = Get-Content -Raw -Encoding UTF8 $file | ConvertFrom-Json } catch { return $o }
  foreach ($x in @($j.runs | Where-Object { $_ })) {
    $t = ConvertTo-DashTime $x.time
    if ($null -eq $t) { continue }
    $id = 'import-{0}-{1}' -f $x.key, $t.ToString('yyyyMMddHHmm')
    $o.Runs += @{ Sig = ''; Path = $id; File = $id; Name = $id; Key = [string]$x.key; Start = $t; End = $t; When = [string]$x.when
                  Outcome = [string]$x.result; Note = [string]$x.note; Progress = [string]$x.progress
                  Attention = @(ConvertTo-DashNotes $x.attention)
                  Report = [string]$x.report; Status = $null; Denied = 0; SeqStop = ''; Waiting = $false }
  }
  foreach ($x in @($j.overlays | Where-Object { $_ })) { $o.Overlays[[string]$x.log] = $x.status }
  $o.Notes = @($j.notes | Where-Object { $_ })
  return $o
}

# 結果 -> 狀態文字、等級（good 完成、info 已執行、wait 等待、warn 留意、bad 沒做成）、要提醒的話
function Get-OutcomeView($r) {
  switch ($r.Outcome) {
    'ok'      { return @{ Text = '完成'; Level = 'good'; Tell = '' } }
    'started' { return @{ Text = '進行中'; Level = 'wait'; Tell = '' } }
    'none'    { return @{ Text = '已無次數'; Level = 'good'; Tell = '' } }
    'done'    { return @{ Text = '已執行'; Level = 'info'; Tell = '' } }
    'skip'    { return @{ Text = '未開放'; Level = 'off'; Tell = '' } }
    'wait'    { return @{ Text = '改排稍後'; Level = 'wait'; Tell = '' } }
    'partial' { return @{ Text = '部分完成'; Level = 'warn'; Tell = '只完成一部分' } }
    'fail'    { return @{ Text = '沒做成'; Level = 'bad'; Tell = '沒有做成' } }
    'edge'    { return @{ Text = '沒做成'; Level = 'bad'; Tell = '專用瀏覽器沒開或沒有遊戲分頁，所以沒有執行' } }
    'paused'  { return @{ Text = '暫停略過'; Level = 'warn'; Tell = '排程暫停時略過了，要做的話請手動執行' } }
    'busy'    { return @{ Text = '沒做成'; Level = 'bad'; Tell = '排隊超過 90 分鐘，所以沒有執行' } }
    'killed'  { return @{ Text = '被停止'; Level = 'bad'; Tell = '10 分鐘沒有反應，被自動停止' } }
    'limit'   { return @{ Text = '沒做成'; Level = 'bad'; Tell = 'Claude 用量到上限，恢復後請手動補跑' } }
    'auth'    { return @{ Text = '沒做成'; Level = 'bad'; Tell = 'Claude Code 登入過期，請在終端機執行 claude auth login' } }
    'error'   { return @{ Text = '執行失敗'; Level = 'bad'; Tell = '執行失敗' } }
    default   { return @{ Text = '中斷'; Level = 'warn'; Tell = '中途中斷（被停止、當機或關機）' } }
  }
}

# Windows 排程 -> 儀表板用的簡單資料
function ConvertTo-DashTask($t) {
  $trig = $t.Triggers | Select-Object -First 1
  if (-not $trig -or -not $trig.StartBoundary) { return $null }
  $start = ([DateTimeOffset]::Parse([string]$trig.StartBoundary, [Globalization.CultureInfo]::InvariantCulture)).LocalDateTime
  $kind = 'once'; $hours = 0
  if ($trig.CimClass.CimClassName -eq 'MSFT_TaskDailyTrigger') { $kind = 'daily' }
  if ($trig.Repetition -and $trig.Repetition.Interval) {
    $kind = 'hourly'; $hours = [System.Xml.XmlConvert]::ToTimeSpan([string]$trig.Repetition.Interval).TotalHours
  }
  $key = ''
  if ($t.TaskName -match '^(daily|hourly)-([a-z]+)') { $key = $Matches[2] }
  elseif ($t.TaskName -like 'defend-island-next*') { $key = 'defend' }
  return @{ Name = [string]$t.TaskName; Key = $key; Kind = $kind; Start = $start; Hours = $hours; Enabled = ([string]$t.State -ne 'Disabled') }
}

# 某項目在這個遊戲日的預定時間（已啟用、而且那時排程已經存在）
function Get-DashDue($tasks, [string]$key, [datetime]$dayStart) {
  $base = $key -replace '@.*$', ''
  $dayEnd = $dayStart.AddDays(1)
  foreach ($t in $tasks) {
    if (-not $t.Enabled) { continue }
    if ($t.Key -ne $base -and -not ($t.Key -eq 'all' -and $AllKeys -contains $base)) { continue }
    if ($t.Kind -eq 'hourly') { continue }
    $at = $t.Start
    if ($t.Kind -eq 'daily') {
      $at = $dayStart.Date + $t.Start.TimeOfDay
      if ($at -lt $dayStart) { $at = $at.AddDays(1) }
      if ($at -lt $t.Start) { continue }
    }
    if ($at -lt $dayStart -or $at -ge $dayEnd) { continue }
    if (-not (Test-DashSlot $key $at)) { continue }
    $at
  }
}
function Test-DashSlot([string]$key, [datetime]$at) {
  if ($key -eq 'worldboss@1') { return ($at.Hour -ge 5 -and $at.Hour -lt 16) }
  if ($key -eq 'worldboss@2') { return ($at.Hour -ge 16 -or $at.Hour -lt 5) }
  return $true
}

function New-DashRow([string]$key, [string]$state, [string]$level, [string]$note, [string]$when, $run) {
  return @{ Key = $key; Label = (Get-DashLabel $key); State = $state; Level = $level; Note = $note; When = $when; Run = $run }
}

# 整個儀表板。
#   $tasks    ConvertTo-DashTask 的結果        $running  執行中的紀錄（路徑 -> 工作名稱）
#   $edge     ok / notab / closed             $paused   排程是否暫停
#   $acks     已標示處理過的提醒（key -> 1）  $importFile  匯入檔，可以不存在
#   $past     看過去某一天：$now 傳那個遊戲日的最後一刻。只用那天的紀錄，不看排程與目前狀況，
#             已處理的提醒也列出來，並逐輪列出秘銀巡邏
function Get-DashboardData([datetime]$now, [string]$logDir, $tasks, $running, [string]$edge, [bool]$paused, $acks, [string]$importFile, [bool]$past = $false) {
  $day = Get-GameDayStart $now
  $ref = $now; $since = $day.AddDays(-1); $todayWord = '今日'
  if ($past) { $ref = $day; $since = $day; $todayWord = '當天'; $tasks = @(); $running = @{} }
  $tasks = @($tasks | Where-Object { $_ })
  $import = Read-DashImport $importFile
  $runs = @()
  # 多讀前一天：每小時的巡邏與航海要看最近一次，不受 05:00 換日影響
  foreach ($f in (Get-ChildItem -Path $logDir -Filter '*.log' -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
    if ($f.LastWriteTime -lt $since) { continue }
    $r = Read-RunLog $f
    if (-not $r -or $r.Start -gt $now -or $r.Start -lt $since) { continue }
    if ($import.Overlays.ContainsKey($r.File)) {
      $r = $r.Clone()
      $r.Status = $import.Overlays[$r.File]
      $r.Outcome = [string]$r.Status.result
      $r.Progress = [string]$r.Status.progress
      if ($r.Status.note) { $r.Note = [string]$r.Status.note }
      $r.Attention = @(ConvertTo-DashNotes $r.Status.attention)
    }
    $runs += $r
  }
  $runs += @($import.Runs | Where-Object { $_.Start -ge $since -and $_.Start -le $now })
  $runs = @($runs | Sort-Object { $_.Start })
  $rows = @()
  $att = New-Object System.Collections.ArrayList
  function Add-Att([string]$level, [string]$item, [string]$text, [string]$id, $run) {
    if ($id -and $acks -and $acks.ContainsKey($id)) {
      if (-not $past) { return }
      $text += '（已標示處理）'
    }
    if ($past) { $id = '' }
    [void]$att.Add(@{ Level = $level; Item = $item; Text = $text; Id = $id; Run = $run })
  }
  function Add-RunAtt($r, [string]$label) {
    $v = Get-OutcomeView $r
    if ($v.Tell) {
      $text = $v.Tell
      if ($r.Note) { $text = "$text：$($r.Note)" }
      if ($r.Denied -gt 0) { $text += "（有 $($r.Denied) 個動作被權限擋下）" }
      Add-Att $v.Level $label $text "$($r.File)|outcome" $r
    }
    foreach ($a in $r.Attention) {
      $item = $label; $text = $a.Text
      if ($a.Item -and $a.Item -ne $label) { $item = $a.Item; $text += "（由$($label)回報）" }
      Add-Att 'warn' $item $text "$($r.File)|$($a.Text)" $r
    }
  }

  # -- 系統（過去的日子不適用） --
  $enabled = @($tasks | Where-Object { $_.Enabled })
  if ($past) { $edge = ''; $paused = $false; $import.Notes = @() }
  if ($edge -eq 'closed') { Add-Att 'bad' "專用 $script:BrowserName" '沒有開啟，排程到點也不會執行。請到「控制」分頁開啟並登入遊戲' '' $null }
  elseif ($edge -eq 'notab') { Add-Att 'bad' "專用 $script:BrowserName" '沒有遊戲分頁，排程到點也不會執行。請在裡面打開遊戲並登入' '' $null }
  if ($paused) { Add-Att 'warn' '排程' '目前暫停中，到點的項目會略過' '' $null }
  if ($enabled.Count -eq 0 -and -not $past) { Add-Att 'warn' '排程' '沒有啟用中的排程' '' $null }

  foreach ($x in $import.Notes) {
    $lv = [string]$x.level
    if (@('warn', 'bad') -notcontains $lv) { $lv = 'warn' }
    $info = @{ Start = $null; End = $null; When = '匯入的紀錄'; Report = [string]$x.report }
    Add-Att $lv ([string]$x.item) ([string]$x.text) "note|$($x.id)" $info
  }

  # -- 星曲日常（一次跑 9 項）提早停止 --
  $seq = @($runs | Where-Object { $_.Key -eq 'all' -and $_.Start -ge $day }) | Select-Object -Last 1
  $seqRunning = $false
  foreach ($n in $running.Values) { if ([string]$n -match '^(manual|daily)-all') { $seqRunning = $true } }
  $seqWhy = ''
  if ($seq -and $seq.SeqStop -and -not $seqRunning) {
    $seqWhy = '用量上限或登入問題'
    if ($seq.SeqStop -like 'no game tab*') { $seqWhy = '沒有遊戲分頁' }
  }
  $missed = @()   # 星曲日常沒跑到的項目，合成一則提醒

  # -- 每日項目 --
  $done = 0
  foreach ($key in $DashDaily) {
    $base = $key -replace '@.*$', ''
    $label = Get-DashLabel $key
    $mine = @($runs | Where-Object { $_.Key -eq $base -and $_.Start -ge $day -and (Test-DashSlot $key $_.Start) })
    $due = @(Get-DashDue $tasks $key $day | Sort-Object)
    $next = $due | Where-Object { $_ -gt $now } | Select-Object -First 1
    $live = $mine | Where-Object { $running.ContainsKey($_.Path) } | Select-Object -Last 1
    if ($live -and $live.Waiting) { $rows += New-DashRow $key '排隊中' 'wait' '等前面的工作做完' ((Format-DashTime $live.Start $ref) + ' 開始排隊') $null; continue }
    if ($live) { $rows += New-DashRow $key '執行中' 'wait' '' ((Format-DashTime $live.Start $ref) + ' 開始') $null; continue }
    # 做完過就算做完；之後再跑一次只會是「已無次數」
    $r = $mine | Where-Object { $_.Outcome -eq 'ok' } | Select-Object -Last 1
    if (-not $r) { $r = $mine | Where-Object { $_.Outcome -eq 'none' } | Select-Object -Last 1 }
    if (-not $r) { $r = $mine | Where-Object { $_.Outcome -eq 'started' } | Select-Object -Last 1 }
    if (-not $r) { $r = $mine | Select-Object -Last 1 }
    if ($key -eq 'spirit') {
      $seen = Get-SpiritSeen $runs $day
      if ($seen) { $by = "$(Format-DashTime $seen.Run.Start $ref) 的$(Get-DashLabel $seen.Run.Key)" }
      if ($seen -and $seen.Count -ge 60) {
        $done++
        $note = '60/60'
        if ($seen.Run.Key -ne 'spirit') { $note += "　由 $by 確認" }
        $show = $seen.Run
        if ($r) { $show = $r; foreach ($a in $r.Attention) { Add-Att 'warn' $label $a.Text "$($r.File)|$($a.Text)" $r } }
        $rows += New-DashRow $key '完成' 'good' $note (Format-DashTime $seen.Run.Start $ref) $show
        continue
      }
      if ($r -and @('ok', 'started') -contains $r.Outcome) {
        $r = $r.Clone()
        $state = '進行中'; $level = 'wait'; $note = $r.Note
        if ($seen -and $seen.Run.Key -ne 'spirit' -and $seen.Run.Start -gt $r.Start) {
          $state = '部分完成'; $level = 'warn'; $note = "$($seen.Count)/60　由 $by 看到，還沒打滿"
          Add-Att 'warn' $label "只打到 $($seen.Count)/60（由 $by 看到），要打滿請再執行一次" "$($r.File)|short" $r
        } elseif (($now - $r.End).TotalMinutes -gt 35) {
          $state = '已開打，未確認'; $level = 'info'; $note = '還沒有項目看到打完的次數'
        }
        $rows += New-DashRow $key $state $level $note (Format-DashTime $r.End $ref) $r
        Add-RunAtt $r $label
        continue
      }
    }
    if ($r) {
      $v = Get-OutcomeView $r
      if ($v.Level -eq 'good') { $done++ }
      $note = (@($r.Progress, $r.Note) | Where-Object { $_ }) -join '　'
      if ($r.Outcome -eq 'done' -and -not $note) { $note = '沒有狀態摘要，請看回報內容' }
      elseif (-not $note) { $note = $v.Tell }
      $when = Format-DashTime $r.End $ref
      if ($r.When) { $when = $r.When }
      if ($next -and $v.Level -ne 'good') { $when += "，下次 $(Format-DashTime $next $ref)" }
      $rows += New-DashRow $key $v.Text $v.Level $note $when $r
      Add-RunAtt $r $label
      continue
    }
    if ($next) { $rows += New-DashRow $key '等待中' 'wait' '' ('預定 ' + (Format-DashTime $next $ref)) $null; continue }
    if ($due.Count -gt 0) {
      $at = $due[-1]
      if (($seqRunning -and $AllKeys -contains $base) -or ($now - $at).TotalMinutes -lt 5) {
        $rows += New-DashRow $key '排隊中' 'wait' '等前面的工作做完' ('預定 ' + (Format-DashTime $at $ref)) $null
      } else {
        $rows += New-DashRow $key '沒有執行' 'bad' '時間到了但沒有執行紀錄' ('預定 ' + (Format-DashTime $at $ref)) $null
        if ($AllKeys -contains $base) { $missed += $label }
        else { Add-Att 'bad' $label "預定 $(Format-DashTime $at $ref)，但沒有執行（電腦可能睡眠或沒登入 Windows）" "missed|$key|$($day.ToString('yyyyMMdd'))" $null }
      }
      continue
    }
    if ($past) { $rows += New-DashRow $key '沒有紀錄' 'off' '那天沒有執行紀錄' '' $null; continue }
    $rows += New-DashRow $key '未排程' 'off' '這個遊戲日沒有排程' '' $null
  }

  if ($seqWhy -or $missed.Count -gt 0) {
    $text = '時間到了但沒有執行'
    if ($seqWhy) { $text = "提早停止（$seqWhy）" } elseif (-not $seq) { $text = '時間到了但沒有執行（電腦可能睡眠或沒登入 Windows）' }
    if ($missed.Count -gt 0) { $text += "，沒跑的 $($missed.Count) 項：" + ($missed -join '、') }
    Add-Att 'bad' '星曲日常' $text "seq|$($day.ToString('yyyyMMdd'))|$($missed.Count)" $seq
  }

  # -- 秘銀巡邏 --
  $all = @($runs | Where-Object { $_.Key -eq 'mithril' })
  $live = $all | Where-Object { $running.ContainsKey($_.Path) } | Select-Object -Last 1
  $ended = @($all | Where-Object { -not $running.ContainsKey($_.Path) })
  $last = $ended | Select-Object -Last 1
  $task = $enabled | Where-Object { $_.Key -eq 'mithril' -and $_.Kind -eq 'hourly' } | Select-Object -First 1
  if ($last) {
    $v = Get-OutcomeView $last
    $state = $v.Text; $level = $v.Level
    if ($last.Outcome -eq 'ok' -or $last.Outcome -eq 'none') { $state = '正常' }
    $bits = @()
    $s = $last.Status
    if ($s -and $s.mine) { $bits += [string]$s.mine }
    if ($s) {
      $p = ConvertTo-DashTime $s.protect
      if ($p -and $p -gt $ref) { $bits += "保護到 $(Format-DashTime $p $ref)" } elseif ($p) { $bits += '保護已過期' }
      $w = ConvertTo-DashTime $s.reward
      if ($w) { $bits += "獎勵到 $(Format-DashTime $w $ref)" }
    }
    if ($bits.Count -eq 0) { if ($last.Note) { $bits += $last.Note } elseif ($v.Tell) { $bits += $v.Tell } else { $bits += '沒有狀態摘要，請看回報內容' } }
    $today = @($ended | Where-Object { $_.Start -ge $day })
    $bad = @($today | Where-Object { @('good', 'info') -notcontains (Get-OutcomeView $_).Level }).Count
    if ($today.Count -gt 0) { $t = "$todayWord $($today.Count) 輪"; if ($bad -gt 0) { $t += "（$bad 輪沒做好）" }; $bits += $t }
    $when = '上輪 ' + (Format-DashTime $last.Start $ref)
    if ($live) { $state = '執行中'; $level = 'wait' }
    $rows += New-DashRow 'mithril' $state $level ($bits -join '　') $when $last
    if ($past) { foreach ($x in $ended) { Add-RunAtt $x "秘銀巡邏 $(Format-DashTime $x.Start $ref)" } }
    else { Add-RunAtt $last (Get-DashLabel 'mithril') }
    if ($task -and -not $live -and -not $paused -and $running.Count -eq 0 -and ($now - $last.Start).TotalMinutes -gt ($task.Hours * 60 + 15) -and ($now - $task.Start).TotalMinutes -gt 15) {
      Add-Att 'bad' (Get-DashLabel 'mithril') "上一輪是 $(Format-DashTime $last.Start $ref)，之後沒有再執行（電腦可能睡眠或沒登入 Windows）" "stale|$($last.File)" $last
    }
  } elseif ($live) { $rows += New-DashRow 'mithril' '執行中' 'wait' '' ((Format-DashTime $live.Start $ref) + ' 開始') $null }
  elseif ($task) { $rows += New-DashRow 'mithril' '等待中' 'wait' '還沒有巡邏紀錄' '' $null }
  elseif ($past) { $rows += New-DashRow 'mithril' '沒有紀錄' 'off' '那天沒有執行紀錄' '' $null }
  else { $rows += New-DashRow 'mithril' '未排程' 'off' '' '' $null }

  # -- 航海：巡邏或單獨執行時回報的最新船況 --
  $v = @($runs | Where-Object { ($_.Key -eq 'mithril' -or $_.Key -eq 'voyage') -and $_.Status -and $null -ne $_.Status.ships }) | Select-Object -Last 1
  if ($v) {
    $back = ConvertTo-DashTime $v.Status.shipsBack
    $idle = 0; [void][int]::TryParse([string]$v.Status.idle, [ref]$idle)
    $note = "捕撈中 $($v.Status.ships) 艘"
    if ($idle -gt 0) { $note += "　閒置 $idle 艘" }
    if ($back) { $note += "　$(Format-DashTime $back $ref) 回港" }
    $state = '捕撈中'; $level = 'good'
    if ($back -and $back -le $ref) { $state = '已回港'; $level = 'wait' }
    elseif ($idle -gt 0 -or [string]$v.Status.ships -eq '0') { $state = '有船閒置'; $level = 'warn' }
    $rows += New-DashRow 'voyage' $state $level $note ('檢核 ' + (Format-DashTime $v.End $ref)) $v
  } elseif ($past) { $rows += New-DashRow 'voyage' '沒有紀錄' 'off' '那天沒有檢核紀錄' '' $null }
  else { $rows += New-DashRow 'voyage' '還沒檢核' 'off' '下一輪秘銀巡邏會檢核' '' $null }
  $vr = @($runs | Where-Object { $_.Key -eq 'voyage' -and $_.Start -ge $day -and -not $running.ContainsKey($_.Path) }) | Select-Object -Last 1
  if ($vr) { Add-RunAtt $vr (Get-DashLabel 'voyage') }

  # -- 英靈戰役：秘銀巡邏收尾時體力夠就打，也可以單獨執行。合計今天打的次數，看最近一次的結果 --
  $all = @($runs | Where-Object { $_.Key -eq 'campaign' -or ($_.Key -eq 'mithril' -and $_.Status -and $_.Status.stamina) })
  $live = $all | Where-Object { $running.ContainsKey($_.Path) } | Select-Object -Last 1
  $campDone = @($all | Where-Object { -not $running.ContainsKey($_.Path) })
  $last = $campDone | Select-Object -Last 1
  if ($live -and $live.Key -eq 'campaign') { $rows += New-DashRow 'campaign' '執行中' 'wait' '' ((Format-DashTime $live.Start $ref) + ' 開始') $null }
  elseif ($last) {
    $o = Get-OutcomeView $last
    $state = $o.Text; $level = $o.Level
    if ($last.Key -eq 'mithril') { $state = '完成'; $level = 'good'; if (@($last.Attention | Where-Object { $_.Item -eq (Get-DashLabel 'campaign') }).Count -gt 0) { if ([string]$last.Status.sweeps -match '^[1-9]') { $state = '部分完成'; $level = 'warn' } else { $state = '沒做成'; $level = 'bad' } } elseif ([string]$last.Status.sweeps -notmatch '^[1-9]') { $state = '不用打' } }
    elseif ($last.Outcome -eq 'none') { $state = '不用打' }
    $sum = 0
    foreach ($x in $campDone) { $n = 0; if ($x.Start -ge $day -and $x.Status -and [int]::TryParse([string]$x.Status.sweeps, [ref]$n)) { $sum += $n } }
    $bits = @("$todayWord 掃蕩 $sum 次")
    if ($last.Status -and $last.Status.stamina) { $bits += "體力 $($last.Status.stamina)" }
    if ($last.Status -and $null -ne $last.Status.left) { $bits += "收益次數剩 $($last.Status.left)" }
    # 古戰場討伐令：合計今天用的，剩餘數量看最近一次有讀到的
    $used = 0; $have = $null
    foreach ($x in $campDone) { if (-not $x.Status) { continue }; $n = 0; if ($x.Start -ge $day -and [int]::TryParse([string]$x.Status.tokensUsed, [ref]$n)) { $used += $n }; if ([int]::TryParse([string]$x.Status.tokens, [ref]$n)) { $have = $n } }
    if ($used -gt 0 -or $null -ne $have) { $word = "討伐令用 $used 個"; if ($null -ne $have) { $word += "、剩 $have 個" }; $bits += $word }
    if ($last.Key -eq 'campaign') { if ($last.Note) { $bits += $last.Note } elseif ($o.Tell) { $bits += $o.Tell } }
    $rows += New-DashRow 'campaign' $state $level ($bits -join '　') ('檢查 ' + (Format-DashTime $last.End $ref)) $last
    # 巡邏的提醒已經在秘銀巡邏那段列過
    if ($past) { foreach ($x in $campDone) { if ($x.Key -eq 'campaign') { Add-RunAtt $x (Get-DashLabel 'campaign') } } }
    elseif ($last.Key -eq 'campaign') { Add-RunAtt $last (Get-DashLabel 'campaign') }
  }
  elseif ($past) { $rows += New-DashRow 'campaign' '沒有紀錄' 'off' '那天沒有執行紀錄' '' $null }
  else { $rows += New-DashRow 'campaign' '還沒檢查' 'off' '有設定關卡的話，下一輪秘銀巡邏會檢查體力' '' $null }

  # -- 過去的日子：逐輪列出秘銀巡邏，點了可以看那一輪的回報 --
  if ($past) {
    foreach ($x in $ended) {
      $o = Get-OutcomeView $x
      $text = $x.Note
      if (-not $text) { $text = $o.Tell }
      if (-not $text) { $text = '沒有狀態摘要，請看回報內容' }
      $row = New-DashRow "mithril#$($x.Start.ToString('MMddHHmm'))" $o.Text $o.Level $text (Format-DashTime $x.Start $ref) $x
      $row.Label = '　└ 巡邏 ' + $x.Start.ToString('HH:mm')
      $rows += $row
    }
  }

  $sorted = @($att | Where-Object { $_.Level -eq 'bad' }) + @($att | Where-Object { $_.Level -ne 'bad' })
  return @{ Day = $day; Done = $done; Total = $DashDaily.Count; Rows = $rows; Attention = $sorted }
}

# 有紀錄的遊戲日，新的在前，第一個一定是今天。只看檔名，不讀內容。
function Get-DashDays([datetime]$now, [string]$logDir, [string]$importFile) {
  $today = Get-GameDayStart $now
  $seen = @{ $today = 1 }
  foreach ($f in (Get-ChildItem -Path $logDir -Filter '*.log' -File -ErrorAction SilentlyContinue)) {
    if ($f.BaseName -notmatch '^(\d{8}-\d{6})-') { continue }
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($Matches[1], 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture, 'None', [ref]$d)) { $seen[(Get-GameDayStart $d)] = 1 }
  }
  foreach ($r in (Read-DashImport $importFile).Runs) { $seen[(Get-GameDayStart $r.Start)] = 1 }
  return @($seen.Keys | Where-Object { $_ -le $today } | Sort-Object -Descending)
}

# ---- 已標示處理過的提醒（保留 14 天） ----
function Get-DashAcks([string]$file) {
  $h = @{}
  if (Test-Path $file) {
    try {
      $j = Get-Content -Raw -Encoding UTF8 $file | ConvertFrom-Json
      foreach ($x in @($j)) { if ($x.id -and [datetime]$x.at -gt (Get-Date).AddDays(-14)) { $h[[string]$x.id] = [string]$x.at } }
    } catch {}
  }
  return $h
}
function Save-DashAcks([string]$file, $acks) {
  $list = @($acks.Keys | ForEach-Object { [pscustomobject]@{ id = $_; at = $acks[$_] } })
  [IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $list -Depth 3), (New-Object Text.UTF8Encoding($false)))
}
