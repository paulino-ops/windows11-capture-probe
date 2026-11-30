switch ($Stage) {
    'win-e' {
        # Run by Probe-Capture.ps1 on the disposable Windows runner.
        $folder = (New-Item -ItemType Directory -Path (Join-Path $env:RUNNER_TEMP 'Capture-Demo') -Force).FullName
        'Dados ficticios' | Set-Content -LiteralPath (Join-Path $folder 'Exemplo.txt')

        [CaptureProbe]::Chord(0x5b,0x44)
        Start-Sleep -Milliseconds 450
        $diagnostic.checks.win_e_duration = Record 'win-e' {
            Act 0x5b 0x45 'Windows+E'
            [void](Wait-Until { [CaptureProbe]::ForegroundClass() -eq 'CabinetWClass' } 'Windows + E não abriu o Explorador em primeiro plano.')
            [CaptureProbe]::Chord(0x11,0x4c)
            [Windows.Forms.SendKeys]::SendWait($folder)
            [Windows.Forms.SendKeys]::SendWait('{ENTER}')
            $expectedUrl = [Uri]::new($folder).AbsoluteUri
            $shell = New-Object -ComObject Shell.Application
            [void](Wait-Until {
                @($shell.Windows() | Where-Object LocationURL -eq $expectedUrl).Count -gt 0
            } 'O Explorador não chegou à pasta fictícia.')
        }
    }
    'win-v' {
        $clipboardSettings = Get-ItemProperty 'HKCU:\Software\Microsoft\Clipboard' -ErrorAction SilentlyContinue
        if ($clipboardSettings -and $clipboardSettings.PSObject.Properties['EnableCloudClipboard'] -and $clipboardSettings.EnableCloudClipboard -ne 0) {
            throw 'Sincronização da Área de Transferência ativa no perfil de teste.'
        }
        $fixture = Open-Fixture 'Windows capture probe - texto ficticio'
        Focus-Fixture $fixture
        $diagnostic.checks.win_v_duration = Record 'win-v' {
            $historyEnabled = $clipboardSettings -and $clipboardSettings.PSObject.Properties['EnableClipboardHistory'] -and $clipboardSettings.EnableClipboardHistory -eq 1
            if (-not $historyEnabled) {
                Act 0x5b 0x56 'Windows+V'
                $button = Wait-Until { Clipboard-Element 'Turn on' } 'O painel da Área de Transferência não mostrou o botão Turn on.'
                Click-Element $button
                Start-Sleep -Milliseconds 500
                Focus-Fixture $fixture
            }
            foreach ($text in @('Rascunho azul','Rascunho verde')) {
                [CaptureProbe]::Chord(0x11,0x41)
                [Windows.Forms.SendKeys]::SendWait($text)
                [CaptureProbe]::Chord(0x11,0x41)
                Act 0x11 0x43 'Ctrl+C'
                Start-Sleep -Milliseconds 550
            }
            [CaptureProbe]::Chord(0x11,0x41)
            [Windows.Forms.SendKeys]::SendWait('{BACKSPACE}')
            [void](Wait-Until {
                (Test-Path -LiteralPath "$($fixture.Ready).text") -and
                ([IO.File]::ReadAllText("$($fixture.Ready).text") -eq '')
            } 'A aplicação de teste não confirmou o campo vazio.')
            Act 0x5b 0x56 'Windows+V'
            $first = Wait-Until { Clipboard-Element 'Rascunho azul' } 'O histórico não mostrou a entrada fictícia anterior.'
            Start-Sleep -Milliseconds 850
            Click-Element $first
            [void](Wait-Until {
                (Test-Path -LiteralPath "$($fixture.Ready).text") -and
                ([IO.File]::ReadAllText("$($fixture.Ready).text") -eq 'Rascunho azul')
            } 'O histórico não colou o texto anterior na aplicação de teste.')
        }
    }
    'win-d' {
        $fixture = Open-Fixture 'Windows capture probe - primeira janela'
        $other = Open-Fixture 'Windows capture probe - segunda janela' 285 225
        Focus-Fixture $other
        $diagnostic.checks.win_d_duration = Record 'win-d' {
            Act 0x5b 0x44 'Windows+D'
            [void](Wait-Until {
                [CaptureProbe]::ForegroundClass() -in @('Progman','WorkerW') -or
                ([CaptureProbe]::IsIconic($fixture.Handle) -and [CaptureProbe]::IsIconic($other.Handle))
            } 'O primeiro Windows + D não mostrou o ambiente de trabalho.')
            Start-Sleep -Milliseconds 900
            Act 0x5b 0x44 'Windows+D'
            [void](Wait-Until {
                [CaptureProbe]::IsWindowVisible($fixture.Handle) -and [CaptureProbe]::IsWindowVisible($other.Handle) -and
                -not [CaptureProbe]::IsIconic($fixture.Handle) -and -not [CaptureProbe]::IsIconic($other.Handle) -and
                [CaptureProbe]::GetForegroundWindow() -in @($fixture.Handle,$other.Handle)
            } 'O segundo Windows + D não repôs as duas janelas.')
        }
    }
}
