# preparar-computador.ps1 - prepara um computador Windows de uma vez: rede no DHCP, remoção do OpenVPN, FortiClient
# VPN, inventário no GLPI, papel de parede padrão e TightVNC. Feito para o próprio usuário rodar: não mostra nem pede
# senha. É um arquivo só: cada parte é um script completo, mais abaixo, e nada mais é baixado deste repositório.
#
# Uso, num PowerShell (pergunta o que fazer; se não for administrador, abre na hora uma janela de administrador):
#   irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1" | iex
#
# Sem perguntas, com parâmetros:
#   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) `
#       -Dhcp -RemoverOpenVpn -FortiClient "https://drive.google.com/file/d/<id>/view" `
#       -GlpiServidor "https://glpi.exemplo.com/" -GlpiTag CLIENTE `
#       -PapelDeParede "https://drive.google.com/file/d/<id>/view" -Bloquear `
#       -VncPermitirDe 10.0.0.10-10.0.0.20 -EnviarLogPara "https://script.google.com/macros/s/<id>/exec"
#
# Uma parte sozinha, com os parâmetros dela, que estão no começo de cada parte, mais abaixo. Só com -Parte, sem outros
# parâmetros, a parte abre o menu dela:
#   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte glpi-agent -Remover
#   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte forticlient -Verificar
#   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte papel-de-parede
#   Valores com ponto, como versões, vão entre aspas (-Versao '1.20'): sem aspas, 1.20 vira o número 1.2.
#
# Parâmetros (cada parte só roda se receber o que precisa):
#   -Dhcp                       passa para DHCP as placas de rede com IP ou DNS fixo (parte rede-dhcp). Roda primeiro,
#                               para o inventário já sair com o IP novo.
#   -RemoverOpenVpn             remove o OpenVPN e a pasta de configuração do programa (parte remover-openvpn). As
#                               pastas do OpenVPN no perfil dos usuários são listadas e ficam.
#   -FortiClient                link do instalador do FortiClient VPN. Instala só se não houver nenhum FortiClient,
#                               de qualquer versão (parte forticlient).
#   -GlpiServidor, -GlpiTag     GLPI Agent: URL do GLPI e etiqueta do inventário (parte glpi-agent).
#   -PapelDeParede, -Bloquear   papel de parede: link da imagem e se o usuário fica sem poder trocar (parte
#                               papel-de-parede).
#   -VncPermitirDe              TightVNC: IPs ou faixas que podem conectar (parte tightvnc). A senha de administração do
#                               TightVNC é gerada e não é mostrada: ninguém fica sabendo. Para mudar a configuração
#                               dele, rodar de novo.
#   -EnviarLogPara              URL https que recebe o log no fim, por POST, em JSON (computador, usuário, número de
#                               série, data, IP, resumo e o log). Pode ser um Google Apps Script que guarda num Drive.
#   -Parte                      roda só uma parte: rede-dhcp, remover-openvpn, forticlient, glpi-agent,
#                               papel-de-parede ou tightvnc. Os outros parâmetros vão para ela.
#
# O log fica em C:\ProgramData\PreparacaoComputador, um arquivo por rodada (com -Parte, não). Com -EnviarLogPara, a tela
# mostra só uma barra de progresso e, no fim, uma linha dizendo se o relatório chegou ao suporte: as mensagens vão só
# para o log. Sem -EnviarLogPara, no menu e com -Parte, as mensagens aparecem na tela. Rodar de novo reconfigura o que
# for informado.
#
# Salvar este arquivo em UTF-8 SEM BOM. Com BOM, o "irm | iex" falha.
# Não colocar aqui endereços, links, etiquetas nem nomes de clientes: o repositório é público.

& {
    # PositionalBinding desligado: um valor solto não cai num parâmetro daqui, vai para o $Resto.
    [CmdletBinding(PositionalBinding = $false)]
    param(
        [ValidateSet('rede-dhcp', 'remover-openvpn', 'forticlient', 'glpi-agent', 'papel-de-parede', 'tightvnc')]
        [string] $Parte,
        [switch] $Dhcp,
        [switch] $RemoverOpenVpn,
        [string] $FortiClient,
        [string] $GlpiServidor,
        [string] $GlpiTag = '',
        [string] $PapelDeParede,
        [switch] $Bloquear,
        [string[]] $VncPermitirDe,
        [string] $EnviarLogPara,
        # Com -Parte, os parâmetros da parte. Sem -Parte, precisa ficar vazio.
        [Parameter(ValueFromRemainingArguments = $true)]
        [object[]] $Resto
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $UrlScript = 'https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1'
    $PastaLog = Join-Path $env:ProgramData 'PreparacaoComputador'
    $Interativo = ($PSBoundParameters.Count -eq 0)
    # O comando do usuário: a tela mostra só a barra de progresso, e as mensagens vão só para o log, que segue para o
    # suporte. O menu e o -Parte são do suporte e mostram tudo.
    $Silencioso = (-not $Parte -and -not $Interativo -and [bool] $EnviarLogPara)
    $Progresso = @{ Passo = 0; Total = 0 }
    $LinhasLog = New-Object Collections.Generic.List[string]
    $arquivoLog = $null

    function Test-Administrador {
        $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
        (New-Object Security.Principal.WindowsPrincipal $identidade).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Sem administrador, abre na hora uma janela de administrador com o mesmo comando e os mesmos parâmetros.
    function Start-Administrador($Parametros) {
        $argumentos = @(foreach ($item in $Parametros.GetEnumerator()) {
            $valor = $item.Value
            if ($item.Key -eq 'Resto') {
                # Os parâmetros da parte vão como foram escritos: os nomes soltos e os valores entre aspas.
                foreach ($v in @($valor)) {
                    if ($v -is [string] -and $v -match '^-[A-Za-z]\w*:?$') { $v }
                    elseif ($v -is [bool]) { "`$$v" }
                    elseif ($v -is [array]) { @($v | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',' }
                    else { "'" + ("$v" -replace "'", "''") + "'" }
                }
            }
            elseif ($valor -is [switch]) { if ($valor.IsPresent) { "-$($item.Key)" } }
            elseif ($valor -is [array]) { "-$($item.Key) " + (@($valor | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',') }
            else { "-$($item.Key) '" + ("$valor" -replace "'", "''") + "'" }
        })
        $comando = if ($argumentos.Count) { "& ([scriptblock]::Create((irm '$UrlScript'))) $($argumentos -join ' ')" }
                   else { "irm '$UrlScript' | iex" }
        if ($Silencioso) {
            # A janela nova fecha depois do Enter: não fica um PowerShell de administrador aberto na mão do usuário,
            # que pode ter recebido a senha de outra pessoa.
            $comando = "$comando; Write-Host ''; Read-Host 'Pressione Enter para fechar esta janela' | Out-Null"
            $opcoes = @('-NoProfile', '-NoLogo', '-ExecutionPolicy', 'Bypass', '-Command', $comando)
            Show-Progresso 'Esperando a permissão de administrador'
        }
        else {
            Write-Warning 'É preciso um PowerShell de administrador. Abrindo uma janela de administrador: aceite o aviso do Windows.'
            $opcoes = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $comando)
        }
        try { Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -ArgumentList $opcoes }
        catch { Write-Host 'Sem a permissão de administrador, nada foi feito.' -ForegroundColor Red }
        finally { Hide-Progresso }
    }

    function Read-SimNao([string] $Pergunta, [bool] $Padrao = $true) {
        $opcoes = if ($Padrao) { '[S/n]' } else { '[s/N]' }
        while ($true) {
            $resposta = (Read-Host "$Pergunta $opcoes").Trim().ToLower()
            if ($resposta -eq '') { return $Padrao }
            if (@('s', 'sim') -contains $resposta) { return $true }
            if (@('n', 'nao', 'não') -contains $resposta) { return $false }
        }
    }

    # A barra de progresso, só no modo silencioso. O $ProgressPreference deste script fica desligado, para o
    # Invoke-WebRequest não desenhar a barra dele: aqui ele é ligado só para a chamada.
    function Show-Progresso([string] $Texto) {
        if (-not $Silencioso) { return }
        $ProgressPreference = 'Continue'
        $status = if ($Progresso.Total -and $Progresso.Passo) { "Passo $($Progresso.Passo) de $($Progresso.Total): $Texto" } else { $Texto }
        $feito = if ($Progresso.Total) { [int] (100 * [Math]::Max(0, $Progresso.Passo - 1) / $Progresso.Total) } else { 0 }
        Write-Progress -Id 1 -Activity 'Preparando o computador' -Status $status -PercentComplete $feito
    }

    function Hide-Progresso {
        if (-not $Silencioso) { return }
        $ProgressPreference = 'Continue'
        Write-Progress -Id 1 -Activity 'Preparando o computador' -Completed
    }

    # Uma linha do log do modo silencioso: guardada para o envio e gravada no arquivo, quando ele já existe.
    function Add-LinhaLog([string] $Texto) {
        $linha = if ($Texto) { '{0:HH:mm:ss}  {1}' -f (Get-Date), $Texto } else { '' }
        $LinhasLog.Add($linha)
        if ($arquivoLog) { Add-Content -LiteralPath $arquivoLog -Value $linha -Encoding UTF8 }
    }

    # O que o Write-Host e o Write-Warning escreveram, desviado para o log (3>&1 6>&1), ou o que saiu solto.
    function ConvertTo-TextoLog($Registro) {
        if ($Registro -is [Management.Automation.InformationRecord]) { return "$($Registro.MessageData)" }
        if ($Registro -is [Management.Automation.WarningRecord]) { return "AVISO: $($Registro.Message)" }
        ($Registro | Out-String).TrimEnd()
    }

    # Mensagem fora da rodada desviada (o erro geral e o envio do log): no modo silencioso, vai só para o log.
    function Write-Mensagem([string] $Texto, [string] $Cor = '') {
        if ($Silencioso) { Add-LinhaLog $Texto }
        elseif ($Cor) { Write-Host $Texto -ForegroundColor $Cor }
        else { Write-Host $Texto }
    }

    # Roda uma parte, que está neste arquivo, mais abaixo. A chamada escreve os parâmetros por extenso.
    function Invoke-Parte([string] $Titulo, [string] $Nome, [scriptblock] $Chamada) {
        $Progresso.Passo += 1
        Show-Progresso $Titulo
        Write-Host ''
        Write-Host "==== $Titulo" -ForegroundColor Cyan
        try { & $Chamada $Codigos[$Nome] }
        catch { Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red }
    }

    # Logo depois da troca para DHCP, a rede pode levar alguns segundos para voltar, e as partes seguintes baixam
    # instaladores.
    function Wait-Rede {
        for ($tentativa = 1; $tentativa -le 6; $tentativa++) {
            try { Invoke-WebRequest -Uri 'https://github.com' -Method Head -UseBasicParsing -TimeoutSec 10 | Out-Null; return }
            catch { Start-Sleep -Seconds 5 }
        }
    }

    # Pasta em ProgramData para o script gravar como administrador. Um usuário comum consegue criar a pasta antes, para
    # decidir onde o administrador grava, ou trocá-la por um atalho. Por isso a pasta nova já nasce com as permissões
    # (administradores e SYSTEM gravam, usuários só leem: o usuário anexa o log no chamado), e uma pasta que já existia
    # só é usada se for de administradores ou do SYSTEM, que um usuário comum não consegue trocar. Usada também pela
    # parte rede-dhcp.
    function New-PastaProtegida([string] $Caminho) {
        $administradores = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
        $sistema = New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $acl.SetOwner($administradores)
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($regra in @(@('S-1-5-32-544', 'FullControl'), @('S-1-5-18', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
            $conta = New-Object Security.Principal.SecurityIdentifier $regra[0]
            $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($conta, $regra[1], 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
        }
        if (-not (Test-Path -LiteralPath $Caminho)) { [void] [IO.Directory]::CreateDirectory($Caminho, $acl) }

        $item = Get-Item -LiteralPath $Caminho -Force
        if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "$Caminho não é uma pasta comum (é arquivo ou atalho). Apague e rode de novo."
        }
        $dono = $item.GetAccessControl('Owner').GetOwner([Security.Principal.SecurityIdentifier])
        if ($dono -ne $administradores -and $dono -ne $sistema) {
            throw "$Caminho foi criada por outra conta ($dono) e não é usada. Apague a pasta e rode de novo."
        }
        Set-Acl -LiteralPath $Caminho -AclObject $acl
    }

    # Com -Parte, os parâmetros dela chegam soltos no $Resto ("-Versao", "2.8.91", "-Remover"...) e viram uma tabela.
    function ConvertTo-Parametros([object[]] $Lista) {
        $tabela = @{}
        if ($null -eq $Lista -or $Lista.Count -eq 0) { return $tabela }
        $nome = $null
        foreach ($item in $Lista) {
            if ($item -is [string] -and $item -match '^-([A-Za-z]\w*):?$') {
                if ($nome) { $tabela[$nome] = $true }
                $nome = $Matches[1]
            }
            elseif ($nome) { $tabela[$nome] = $item; $nome = $null }
            else { throw "Não entendi '$item': os parâmetros da parte vão com o nome, como -Nome valor." }
        }
        if ($nome) { $tabela[$nome] = $true }
        $tabela
    }

    # O que cada parte deixou no computador. Os scripts mostram os próprios erros, e aqui se confere o resultado.
    function Test-Dhcp {
        if ((Get-CimInstance -ClassName Win32_OperatingSystem).ProductType -ne 1) { return $false }
        $chave = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
        foreach ($placa in @(Get-NetAdapter -Physical | Where-Object { $_.Status -ne 'Disabled' })) {
            $interface = Get-NetIPInterface -InterfaceIndex $placa.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if (-not $interface) { continue }
            if ($interface.Dhcp -eq 'Disabled') { return $false }
            $dns = (Get-ItemProperty -Path "$chave\$($placa.InterfaceGuid)" -Name NameServer -ErrorAction SilentlyContinue).NameServer
            if ("$dns".Trim()) { return $false }
        }
        $true
    }

    function Test-OpenVpn {
        $chaves = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')
        $restante = @($chaves | Where-Object { Test-Path -Path $_ } | ForEach-Object { Get-ChildItem -Path $_ } |
            ForEach-Object { Get-ItemProperty -Path $_.PSPath } |
            Where-Object { $_.DisplayName -and ($_.DisplayName -like 'OpenVPN*' -or "$($_.Publisher)" -like 'OpenVPN*') })
        ($restante.Count -eq 0)
    }

    function Test-FortiClient {
        $chaves = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')
        (@(Get-ItemProperty -Path $chaves -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -like 'FortiClient*' }).Count -gt 0)
    }

    function Test-Glpi {
        $servico = Get-Service -Name 'glpi-agent' -ErrorAction SilentlyContinue
        $config = Get-ItemProperty -Path 'HKLM:\SOFTWARE\GLPI-Agent' -ErrorAction SilentlyContinue
        ($servico -and $servico.Status -eq 'Running' -and $config.server -eq $GlpiServidor -and "$($config.tag)" -eq $GlpiTag)
    }

    function Test-PapelDeParede {
        $config = Get-ItemProperty -Path 'HKLM:\SOFTWARE\PapelDeParede' -ErrorAction SilentlyContinue
        $tarefa = Get-ScheduledTask -TaskName 'PapelDeParede' -ErrorAction SilentlyContinue
        ($tarefa -and $config.Origem -eq $PapelDeParede -and [int] $config.Bloqueado -eq [int] $Bloquear.IsPresent)
    }

    function Test-TightVnc {
        $servico = Get-CimInstance -ClassName Win32_Service | Where-Object { $_.PathName -like '*tvnserver.exe*' } | Select-Object -First 1
        ($servico -and $servico.State -eq 'Running')
    }

    # Manda o log ao suporte, que não tem acesso ao computador, e diz se chegou. Se não chegar, o arquivo fica no
    # computador. Fora do modo silencioso, a pasta abre com ele marcado, para anexar no chamado.
    function Send-Log([string] $Url, [string] $Texto, [string] $Arquivo, $Resultado) {
        $erro = ''
        try {
            $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
                ForEach-Object { $_.IPAddress }) -join ', '
            $dados = [ordered]@{
                computador = $env:COMPUTERNAME
                usuario    = "$((Get-CimInstance -ClassName Win32_ComputerSystem).UserName)"   # quem está na tela
                serie      = "$((Get-CimInstance -ClassName Win32_BIOS).SerialNumber)".Trim()
                data       = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
                ip         = $ips
                falhas     = @($Resultado.Keys | Where-Object { -not $Resultado[$_] }).Count
                resumo     = @($Resultado.Keys | ForEach-Object { if ($Resultado[$_]) { "ok     $_" } else { "FALHOU $_" } }) -join "`n"
                log        = $Texto
            }
            $corpo = [Text.Encoding]::UTF8.GetBytes(($dados | ConvertTo-Json -Compress))
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            for ($tentativa = 1; $tentativa -le 3; $tentativa++) {
                try {
                    $resposta = Invoke-RestMethod -Uri $Url -Method Post -ContentType 'application/json; charset=utf-8' -Body $corpo -UseBasicParsing
                    # O receber-log.gs responde {"ok": true|false, "mensagem": ...}.
                    if ($resposta -and $resposta.PSObject.Properties['ok'] -and -not $resposta.ok) { throw "o receptor recusou: $($resposta.mensagem)" }
                    Write-Mensagem 'Log enviado ao suporte.' 'Green'
                    return $true
                }
                catch { $erro = $_.Exception.Message; if ($tentativa -lt 3) { Start-Sleep -Seconds 5 } }
            }
        }
        catch { $erro = $_.Exception.Message }
        Write-Mensagem "Não deu para enviar o log ($erro)." 'Yellow'
        if (-not $Silencioso -and $Arquivo) {
            Write-Host "Anexe no chamado o arquivo $Arquivo (a pasta vai abrir com ele marcado)." -ForegroundColor Yellow
            try { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$Arquivo`"" } catch { }
        }
        $false
    }

    # ============================================================================================================
    # Partes. Cada uma é um script completo, com os parâmetros dela, e roda com -Parte <nome>. A conferência de
    # administrador de cada parte nunca abre outra janela: este script abre a janela de administrador antes de tudo.
    $Codigos = @{}

    # ------------------------------------------------------------------------------------------------------------
    # Parte rede-dhcp - passa para DHCP as placas de rede de um computador Windows que estão com IP ou DNS fixo.
    #
    # Uso, num PowerShell (mostra a configuração e pergunta antes de trocar; se não for administrador, abre na hora uma
    # janela de administrador):
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte rede-dhcp
    #
    # Sem perguntas, com parâmetros:
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte rede-dhcp -Aplicar
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte rede-dhcp -Simular
    #
    # Parâmetros:
    #   -Aplicar   troca sem perguntar.
    #   -Simular   só mostra o que trocaria.
    #   -Espera    segundos de espera pelo endereço do DHCP em cada placa conectada (padrão: 30).
    #
    # O que faz:
    #   - mexe só nas placas físicas: cabo, Wi-Fi e adaptadores USB. Placas virtuais (VPN, Hyper-V, VirtualBox, VMware)
    #     e placas desativadas ficam como estão;
    #   - passa o IPv4 e o DNS para automáticos e tira o gateway fixo. O IPv6 não é mexido;
    #   - numa placa conectada, espera o endereço do DHCP. Se ele não vier, volta a configuração anterior da placa;
    #   - salva a configuração anterior em C:\ProgramData\RedeDhcp, para consulta;
    #   - em Windows Server, não muda nada: servidor fica com IP fixo.
    #   A troca derruba a rede do computador por alguns segundos, e uma conexão remota feita pelo IP antigo cai.
    $Codigos['rede-dhcp'] = {
    [CmdletBinding()]
    param(
        [switch] $Aplicar,
        [switch] $Simular,
        [ValidateRange(10, 300)]
        [int] $Espera = 30
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $UrlScript = 'https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/rede-dhcp.ps1'
    $PastaAnterior = Join-Path $env:ProgramData 'RedeDhcp'
    $ChaveInterfaces = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    $Interativo = ($PSBoundParameters.Count -eq 0)

    function Test-Administrador {
        $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
        (New-Object Security.Principal.WindowsPrincipal $identidade).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Sem administrador, abre na hora uma janela de administrador com o mesmo comando e os mesmos parâmetros.
    function Start-Administrador($Parametros) {
        $argumentos = @(foreach ($item in $Parametros.GetEnumerator()) {
            $valor = $item.Value
            if ($valor -is [switch]) { if ($valor.IsPresent) { "-$($item.Key)" } }
            elseif ($valor -is [array]) { "-$($item.Key) " + (@($valor | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',') }
            else { "-$($item.Key) '" + ("$valor" -replace "'", "''") + "'" }
        })
        $comando = if ($argumentos.Count) { "& ([scriptblock]::Create((irm '$UrlScript'))) $($argumentos -join ' ')" }
                   else { "irm '$UrlScript' | iex" }
        Write-Warning 'É preciso um PowerShell de administrador. Abrindo uma janela de administrador: aceite o aviso do Windows.'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $comando)
        }
        catch { Write-Host 'Sem a permissão de administrador, nada foi feito.' -ForegroundColor Red }
    }

    function Read-SimNao([string] $Pergunta, [bool] $Padrao = $true) {
        $opcoes = if ($Padrao) { '[S/n]' } else { '[s/N]' }
        while ($true) {
            $resposta = (Read-Host "$Pergunta $opcoes").Trim().ToLower()
            if ($resposta -eq '') { return $Padrao }
            if (@('s', 'sim') -contains $resposta) { return $true }
            if (@('n', 'nao', 'não') -contains $resposta) { return $false }
        }
    }

    function Invoke-Netsh([string[]] $Argumentos) {
        $saida = & netsh.exe @Argumentos 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw "netsh $($Argumentos -join ' '): $($saida.Trim())" }
    }

    # Placas físicas que têm configuração IPv4. Uma placa desativada não tem, e fica de fora.
    function Get-Placas {
        $adaptadores = @(Get-NetAdapter -Physical | Where-Object { $_.Status -ne 'Disabled' } | Sort-Object -Property Name)
        foreach ($placa in $adaptadores) {
            $indice = $placa.ifIndex
            $interface = Get-NetIPInterface -InterfaceIndex $indice -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if (-not $interface) { continue }

            # DNS fixo fica no valor NameServer da placa. O DNS que vem do DHCP fica em outro valor, o DhcpNameServer.
            $chave = Join-Path $ChaveInterfaces $placa.InterfaceGuid
            $nameServer = "$((Get-ItemProperty -Path $chave -Name NameServer -ErrorAction SilentlyContinue).NameServer)"
            $dns = @($nameServer -split '[,\s]+' | Where-Object { $_ })

            $enderecos = @(Get-NetIPAddress -InterfaceIndex $indice -AddressFamily IPv4 -PrefixOrigin Manual -ErrorAction SilentlyContinue |
                ForEach-Object { [pscustomobject]@{ Ip = $_.IPAddress; Prefixo = [int] $_.PrefixLength } })

            # Com o DHCP desligado, toda rota padrão da placa é gateway fixo. Numa placa desconectada, ela só aparece
            # na configuração guardada (PersistentStore).
            $rotas = @(Get-NetRoute -InterfaceIndex $indice -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -PolicyStore PersistentStore -ErrorAction SilentlyContinue)
            if (-not $rotas.Count) {
                $rotas = @(Get-NetRoute -InterfaceIndex $indice -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue)
            }
            $gateways = @($rotas | Where-Object { $_.NextHop -and $_.NextHop -ne '0.0.0.0' } |
                ForEach-Object { [pscustomobject]@{ Ip = $_.NextHop; Metrica = [int] $_.RouteMetric } })

            $ipFixo = ($interface.Dhcp -eq 'Disabled')
            [pscustomobject]@{
                Nome      = $placa.Name
                Descricao = $placa.InterfaceDescription
                Mac       = $placa.MacAddress
                Indice    = $indice
                Conectada = ($placa.Status -eq 'Up')
                IpFixo    = $ipFixo
                Enderecos = $(if ($ipFixo) { $enderecos } else { @() })
                Gateways  = $(if ($ipFixo) { $gateways } else { @() })
                Dns       = $dns
            }
        }
    }

    function Show-Placas($Placas) {
        foreach ($p in $Placas) {
            $estado = if ($p.Conectada) { 'conectada' } else { 'desconectada' }
            if ($p.IpFixo) {
                $ips = ($p.Enderecos | ForEach-Object { "$($_.Ip)/$($_.Prefixo)" }) -join ', '
                if (-not $ips) { $ips = 'sem endereço' }
                $gateway = ($p.Gateways | ForEach-Object { $_.Ip }) -join ', '
                $ip = "IP fixo $ips" + $(if ($gateway) { ", gateway $gateway" } else { '' })
            }
            else { $ip = 'IP pelo DHCP' }
            $dns = if ($p.Dns.Count) { "DNS fixo $($p.Dns -join ', ')" } else { 'DNS automático' }
            $cor = if ($p.IpFixo -or $p.Dns.Count) { 'Yellow' } else { 'Gray' }
            Write-Host "  $($p.Nome) ($($p.Descricao), $estado): $ip; $dns" -ForegroundColor $cor
        }
    }

    function Save-Anterior($Placas) {
        New-PastaProtegida $PastaAnterior   # do script principal
        $arquivo = Join-Path $PastaAnterior ('anterior-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))
        [pscustomobject]@{ Computador = $env:COMPUTERNAME; Data = (Get-Date).ToString('s'); Placas = $Placas } |
            ConvertTo-Json -Depth 5 | Out-File -FilePath $arquivo -Encoding UTF8 -NoClobber   # arquivo que já existe faz parar
        $arquivo
    }

    function Set-Dhcp($p) {
        if ($p.IpFixo) {
            # O netsh liga o DHCP e apaga o IP fixo. O gateway fixo pode sobrar na configuração guardada: sai à parte.
            Invoke-Netsh @('interface', 'ipv4', 'set', 'address', "name=$($p.Indice)", 'source=dhcp')
            Get-NetRoute -InterfaceIndex $p.Indice -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -PolicyStore PersistentStore -ErrorAction SilentlyContinue |
                Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
        }
        if ($p.Dns.Count) { Invoke-Netsh @('interface', 'ipv4', 'set', 'dnsservers', "name=$($p.Indice)", 'source=dhcp') }
    }

    function Wait-Dhcp($p) {
        $inicio = Get-Date
        $renovou = $false
        while (((Get-Date) - $inicio).TotalSeconds -lt $Espera) {
            $ip = Get-NetIPAddress -InterfaceIndex $p.Indice -AddressFamily IPv4 -PrefixOrigin Dhcp -ErrorAction SilentlyContinue |
                Where-Object { $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1
            if ($ip) { return $ip }
            # Na metade da espera, pede o endereço de novo, sem travar o script.
            if (-not $renovou -and ((Get-Date) - $inicio).TotalSeconds -ge ($Espera / 2)) {
                Start-Process -FilePath 'ipconfig.exe' -ArgumentList @('/renew', "`"$($p.Nome)`"") -WindowStyle Hidden
                $renovou = $true
            }
            Start-Sleep -Seconds 2
        }
        $null
    }

    function Restore-Placa($p) {
        if ($p.IpFixo -and $p.Enderecos.Count) {
            Set-NetIPInterface -InterfaceIndex $p.Indice -AddressFamily IPv4 -Dhcp Disabled
            Get-NetIPAddress -InterfaceIndex $p.Indice -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { $p.Enderecos.Ip -notcontains $_.IPAddress } | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
            $primeiro = $true
            foreach ($e in $p.Enderecos) {
                $parametros = @{ InterfaceIndex = $p.Indice; AddressFamily = 'IPv4'; IPAddress = $e.Ip; PrefixLength = $e.Prefixo }
                if ($primeiro -and $p.Gateways.Count) { $parametros['DefaultGateway'] = $p.Gateways[0].Ip }
                if (-not (Get-NetIPAddress -InterfaceIndex $p.Indice -IPAddress $e.Ip -ErrorAction SilentlyContinue)) {
                    New-NetIPAddress @parametros | Out-Null
                }
                $primeiro = $false
            }
        }
        if ($p.Dns.Count) { Set-DnsClientServerAddress -InterfaceIndex $p.Indice -ServerAddresses $p.Dns }
    }

    # ------------------------------------------------------------ Início

    try {
        # Primeiro de tudo: sem administrador, não faz nada aqui e abre uma janela de administrador.
        if (-not (Test-Administrador)) { Start-Administrador $PSBoundParameters; return }
        if (-not $Interativo -and -not $Aplicar -and -not $Simular) { throw 'Use -Aplicar para trocar ou -Simular para só ver.' }

        $servidor = ((Get-CimInstance -ClassName Win32_OperatingSystem).ProductType -ne 1)

        $placas = @(Get-Placas)
        Write-Host ''
        Write-Host "Placas de rede de $env:COMPUTERNAME" -ForegroundColor Cyan
        if (-not $placas.Count) { Write-Host '  nenhuma placa física ativa.'; return }
        Show-Placas $placas

        $trocar = @($placas | Where-Object { $_.IpFixo -or $_.Dns.Count })
        if (-not $trocar.Count) { Write-Host 'Todas já estão no DHCP. Nada a fazer.' -ForegroundColor Green; return }
        if ($servidor) {
            Write-Warning 'Este Windows é de servidor, e servidor fica com IP fixo. Nada foi mudado.'
            return
        }
        if ($Simular) {
            Write-Host "Passaria para DHCP: $($trocar.Nome -join ', '). Nada foi mudado." -ForegroundColor Yellow
            return
        }
        if ($Interativo) {
            Write-Host ''
            Write-Host 'A troca derruba a rede deste computador por alguns segundos. Uma conexão remota feita pelo IP atual cai.' -ForegroundColor Yellow
            if (-not (Read-SimNao "Passar para DHCP: $($trocar.Nome -join ', ')?" $false)) { Write-Host 'Nada feito.'; return }
        }

        $arquivo = Save-Anterior $trocar
        Write-Host "Configuração anterior salva em $arquivo."

        $falhas = 0
        foreach ($p in $trocar) {
            Write-Host ''
            Write-Host "$($p.Nome):"
            try {
                Set-Dhcp $p
                if (-not $p.IpFixo) { Write-Host '  DNS automático.' -ForegroundColor Green; continue }
                if (-not $p.Conectada) {
                    Write-Host '  DHCP ligado. A placa está desconectada: o endereço vem quando ela for ligada à rede.' -ForegroundColor Green
                    continue
                }
                Write-Host "  DHCP ligado. Esperando o endereço, até $Espera segundos..."
                $ip = Wait-Dhcp $p
                if ($ip) {
                    $gateway = (Get-NetRoute -InterfaceIndex $p.Indice -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                        Select-Object -First 1).NextHop
                    Write-Host "  Novo IP: $($ip.IPAddress)/$($ip.PrefixLength), gateway $gateway." -ForegroundColor Green
                    continue
                }
                $falhas++
                if ($p.Enderecos.Count) {
                    Restore-Placa $p
                    Write-Host '  O DHCP não respondeu. A configuração anterior foi restaurada.' -ForegroundColor Red
                }
                else { Write-Host '  O DHCP não respondeu, e não havia IP fixo para restaurar.' -ForegroundColor Red }
            }
            catch {
                $falhas++
                Write-Host "  Erro: $($_.Exception.Message)" -ForegroundColor Red
                try {
                    Restore-Placa $p
                    Write-Host '  A configuração anterior foi restaurada.' -ForegroundColor Yellow
                }
                catch { Write-Host "  Não deu para restaurar: a configuração anterior está em $arquivo." -ForegroundColor Red }
            }
        }

        Write-Host ''
        if ($falhas) { Write-Host "Terminou com $falhas placa(s) sem DHCP. O motivo está acima." -ForegroundColor Red }
        else { Write-Host "Pronto: as placas de $env:COMPUTERNAME estão no DHCP." -ForegroundColor Green }
    }
    catch {
        Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
    }

    # ------------------------------------------------------------------------------------------------------------
    # Parte remover-openvpn - remove o OpenVPN de um computador Windows, sem janela e sem perguntar nada ao usuário.
    #
    # Uso, num PowerShell (mostra o que achou e pergunta antes de remover; se não for administrador, abre na hora uma
    # janela de administrador):
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte remover-openvpn
    #
    # Sem perguntas, com parâmetros:
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte remover-openvpn -Aplicar
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte remover-openvpn -Simular
    #
    # Parâmetros:
    #   -Aplicar             remove sem perguntar.
    #   -Simular             só mostra o que removeria.
    #   -ManterConfiguracao  não apaga as pastas de configuração do OpenVPN.
    #
    # O que faz:
    #   - fecha o OpenVPN e para os serviços dele;
    #   - desinstala, sem janela, o OpenVPN (OpenVPN GUI, 2.x), o OpenVPN Connect e o driver TAP-Windows da OpenVPN:
    #     tudo o que estiver no Painel de Controle com nome ou fabricante OpenVPN;
    #   - depois, apaga as pastas de configuração do programa, em Arquivos de Programas. As configurações de conexão
    #     (.ovpn) costumam levar o certificado e a chave da VPN: sem o programa, elas só ficam como risco. Se alguma
    #     desinstalação falhar, as pastas ficam;
    #   - as pastas "OpenVPN" e "OpenVPN Connect" do perfil de cada usuário são listadas, com quantos .ovpn têm, e
    #     ficam. O dono do perfil pode trocar uma delas por um atalho (junction) para uma pasta do sistema enquanto o
    #     script roda, e o administrador apagaria o que está do outro lado. Elas se apagam entrando com a conta do
    #     próprio usuário, que só consegue apagar o que já era dele;
    #   - se o Windows pedir para reiniciar (driver de rede), avisa e não reinicia sozinho.
    $Codigos['remover-openvpn'] = {
    [CmdletBinding()]
    param(
        [switch] $Aplicar,
        [switch] $Simular,
        [switch] $ManterConfiguracao
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $UrlScript = 'https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/remover-openvpn.ps1'
    $ChavesDesinstalacao = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    $Interativo = ($PSBoundParameters.Count -eq 0)

    function Test-Administrador {
        $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
        (New-Object Security.Principal.WindowsPrincipal $identidade).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Sem administrador, abre na hora uma janela de administrador com o mesmo comando e os mesmos parâmetros.
    function Start-Administrador($Parametros) {
        $argumentos = @(foreach ($item in $Parametros.GetEnumerator()) {
            $valor = $item.Value
            if ($valor -is [switch]) { if ($valor.IsPresent) { "-$($item.Key)" } }
            elseif ($valor -is [array]) { "-$($item.Key) " + (@($valor | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',') }
            else { "-$($item.Key) '" + ("$valor" -replace "'", "''") + "'" }
        })
        $comando = if ($argumentos.Count) { "& ([scriptblock]::Create((irm '$UrlScript'))) $($argumentos -join ' ')" }
                   else { "irm '$UrlScript' | iex" }
        Write-Warning 'É preciso um PowerShell de administrador. Abrindo uma janela de administrador: aceite o aviso do Windows.'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $comando)
        }
        catch { Write-Host 'Sem a permissão de administrador, nada foi feito.' -ForegroundColor Red }
    }

    function Read-SimNao([string] $Pergunta, [bool] $Padrao = $true) {
        $opcoes = if ($Padrao) { '[S/n]' } else { '[s/N]' }
        while ($true) {
            $resposta = (Read-Host "$Pergunta $opcoes").Trim().ToLower()
            if ($resposta -eq '') { return $Padrao }
            if (@('s', 'sim') -contains $resposta) { return $true }
            if (@('n', 'nao', 'não') -contains $resposta) { return $false }
        }
    }

    # O que está instalado com nome ou fabricante OpenVPN. O driver TAP-Windows vai por último.
    function Get-OpenVpn {
        $itens = foreach ($chave in $ChavesDesinstalacao) {
            if (-not (Test-Path -Path $chave)) { continue }
            foreach ($item in Get-ChildItem -Path $chave) {
                $p = Get-ItemProperty -Path $item.PSPath
                if (-not $p.DisplayName) { continue }
                if ($p.DisplayName -notlike 'OpenVPN*' -and "$($p.Publisher)" -notlike 'OpenVPN*') { continue }
                [pscustomobject]@{
                    Nome        = $p.DisplayName
                    Versao      = $p.DisplayVersion
                    Chave       = $item.PSPath
                    Codigo      = $item.PSChildName
                    Msi         = ($p.WindowsInstaller -eq 1 -and $item.PSChildName -match '^\{[0-9A-Fa-f-]{36}\}$')
                    Desinstalar = "$($p.UninstallString)"
                    Silencioso  = "$($p.QuietUninstallString)"
                }
            }
        }
        @($itens | Sort-Object -Property @{ Expression = { $_.Nome -like 'TAP*' } }, Nome)
    }

    function Test-Atalho([IO.FileSystemInfo] $Item) { [bool] ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) }

    # Uma pasta trocada por um atalho (junction) levaria o script a apagar, como administrador, o que está do outro lado.
    # Fica de fora a pasta que é atalho ou que passa por um atalho abaixo da base (Arquivos de Programas ou o perfil).
    function Test-CaminhoComAtalho([string] $Base, [string] $Caminho) {
        $atual = $Caminho
        while ($atual -and $atual.Length -gt $Base.TrimEnd('\').Length) {
            $item = Get-Item -LiteralPath $atual -Force -ErrorAction SilentlyContinue
            if ($item -and (Test-Atalho $item)) { return $true }
            $atual = Split-Path -Path $atual -Parent
        }
        $false
    }

    function Get-PastasConfiguracao {
        $candidatas = @()
        foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ }) {
            $candidatas += ,@($base, (Join-Path $base 'OpenVPN'), $false)
            $candidatas += ,@($base, (Join-Path $base 'OpenVPN Connect'), $false)
        }
        $perfis = Get-ChildItem -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' |
            ForEach-Object { (Get-ItemProperty -Path $_.PSPath).ProfileImagePath } |
            Where-Object { $_ -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) }
        foreach ($perfil in $perfis) {
            $candidatas += ,@($perfil, (Join-Path $perfil 'OpenVPN'), $true)
            $candidatas += ,@($perfil, (Join-Path $perfil 'AppData\Roaming\OpenVPN Connect'), $true)
        }
        $pastas = foreach ($candidata in $candidatas) {
            if (-not (Test-Path -LiteralPath $candidata[1] -ErrorAction SilentlyContinue)) { continue }
            if (Test-CaminhoComAtalho $candidata[0] $candidata[1]) {
                Write-Host "  fica: $($candidata[1]) é ou passa por um atalho (junction ou link)" -ForegroundColor Yellow
                continue
            }
            [pscustomobject]@{ Base = $candidata[0]; Caminho = $candidata[1]; NoPerfil = $candidata[2] }
        }
        @($pastas | Sort-Object -Property Caminho -Unique)
    }

    # Lista e apaga sem entrar em atalhos: um atalho dentro da pasta sai sozinho, sem o que está do outro lado.
    function Get-ArquivosOvpn([string] $Caminho) {
        foreach ($filho in @(Get-ChildItem -LiteralPath $Caminho -Force -ErrorAction SilentlyContinue)) {
            if (Test-Atalho $filho) { continue }
            if ($filho.PSIsContainer) { Get-ArquivosOvpn $filho.FullName }
            elseif ($filho.Extension -eq '.ovpn') { $filho }
        }
    }

    # Só para as pastas de Arquivos de Programas, onde um usuário comum não grava. Mesmo assim, o caminho inteiro é
    # conferido de novo a cada nível, na hora de apagar. Se virou atalho, fica.
    function Remove-PastaSemAtalhos([string] $Base, [string] $Caminho) {
        if (Test-CaminhoComAtalho $Base $Caminho) { throw 'virou um atalho (junction ou link) e ficou' }
        $item = Get-Item -LiteralPath $Caminho -Force
        foreach ($filho in @(Get-ChildItem -LiteralPath $Caminho -Force)) {
            if ($filho.PSIsContainer -and -not (Test-Atalho $filho)) { Remove-PastaSemAtalhos $Base $filho.FullName; continue }
            if (-not (Test-Atalho $filho) -and ($filho.Attributes -band [IO.FileAttributes]::ReadOnly)) {
                $filho.Attributes = $filho.Attributes -bxor [IO.FileAttributes]::ReadOnly
            }
            $filho.Delete()   # arquivo, ou o próprio atalho, sem o que está do outro lado
        }
        if (Test-CaminhoComAtalho $Base $Caminho) { throw 'virou um atalho (junction ou link) e ficou' }
        $item.Delete()
    }

    # As pastas no perfil de um usuário não são apagadas aqui (ver o cabeçalho da parte): só aparecem na lista.
    function Write-PastasPerfil($Lista) {
        if (-not $Lista.Count) { return }
        foreach ($pasta in $Lista) {
            $ovpn = @(Get-ArquivosOvpn $pasta.Caminho).Count
            Write-Host "  fica: $($pasta.Caminho) ($ovpn configuração(ões) .ovpn), no perfil do usuário" -ForegroundColor Yellow
        }
        Write-Host '  As pastas no perfil de um usuário ficam: para apagar, entre com a conta do usuário.' -ForegroundColor Yellow
    }

    function Stop-OpenVpn {
        Get-Service | Where-Object { $_.Name -like '*openvpn*' -or $_.DisplayName -like '*openvpn*' -or $_.Name -like 'ovpn*' -or $_.Name -like 'agent_ovpn*' } |
            Where-Object { $_.Status -ne 'Stopped' } | ForEach-Object { Stop-Service -Name $_.Name -Force -ErrorAction SilentlyContinue }
        Get-Process | Where-Object { $_.ProcessName -like '*openvpn*' -or $_.ProcessName -like 'ovpn*' } |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }

    # Devolve o código de saída. Instalador MSI pelo msiexec; os antigos (NSIS) pelo desinstalador deles, com /S.
    function Invoke-Desinstalacao($Item) {
        if ($Item.Msi) {
            $processo = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', $Item.Codigo, '/qn', '/norestart') -Wait -PassThru
            return $processo.ExitCode
        }
        $linha = if ($Item.Silencioso) { $Item.Silencioso } else { $Item.Desinstalar }
        if ($linha -match '^\s*"([^"]+)"\s*(.*)$') { $exe = $Matches[1]; $resto = $Matches[2] }
        elseif ($linha -match '^\s*(.+?\.exe)\s*(.*)$') { $exe = $Matches[1]; $resto = $Matches[2] }
        else { throw "comando de desinstalação não reconhecido: $linha" }
        if (-not $Item.Silencioso) { $resto = "$resto /S".Trim() }
        if (-not (Test-Path -LiteralPath $exe)) { throw "desinstalador não encontrado: $exe" }

        if ($resto) { Start-Process -FilePath $exe -ArgumentList $resto -Wait }
        else { Start-Process -FilePath $exe -Wait }
        # O desinstalador antigo se copia para a pasta temporária e volta na hora: espera ele sair do Painel de Controle.
        $inicio = Get-Date
        while ((Test-Path -LiteralPath $Item.Chave) -and ((Get-Date) - $inicio).TotalSeconds -lt 180) { Start-Sleep -Seconds 2 }
        if (Test-Path -LiteralPath $Item.Chave) { throw 'o desinstalador não terminou em 3 minutos' }
        0
    }

    # ------------------------------------------------------------ Início

    try {
        # Primeiro de tudo: sem administrador, não faz nada aqui e abre uma janela de administrador.
        if (-not (Test-Administrador)) { Start-Administrador $PSBoundParameters; return }
        if (-not $Interativo -and -not $Aplicar -and -not $Simular) { throw 'Use -Aplicar para remover ou -Simular para só ver.' }

        $itens = @(Get-OpenVpn)
        $encontradas = if ($ManterConfiguracao) { @() } else { @(Get-PastasConfiguracao) }
        $pastas = @($encontradas | Where-Object { -not $_.NoPerfil })
        $pastasPerfil = @($encontradas | Where-Object { $_.NoPerfil })

        Write-Host ''
        Write-Host "OpenVPN em $env:COMPUTERNAME" -ForegroundColor Cyan
        if (-not $itens.Count -and -not $pastas.Count) {
            if ($pastasPerfil.Count) { Write-Host 'Nada do OpenVPN para remover neste computador.' -ForegroundColor Green; Write-PastasPerfil $pastasPerfil }
            else { Write-Host 'Nada do OpenVPN neste computador.' -ForegroundColor Green }
            return
        }
        foreach ($item in $itens) { Write-Host "  programa: $($item.Nome) $($item.Versao)" -ForegroundColor Yellow }
        foreach ($pasta in $pastas) {
            $ovpn = @(Get-ArquivosOvpn $pasta.Caminho).Count
            Write-Host "  pasta: $($pasta.Caminho) ($ovpn configuração(ões) .ovpn)" -ForegroundColor Yellow
        }
        Write-PastasPerfil $pastasPerfil
        if ($Simular) { Write-Host 'Nada foi removido.'; return }
        if ($Interativo -and -not (Read-SimNao 'Remover tudo isso?' $false)) { Write-Host 'Nada feito.'; return }

        Stop-OpenVpn
        $falhas = 0
        $reiniciar = $false
        foreach ($item in $itens) {
            if (-not (Test-Path -LiteralPath $item.Chave)) { continue }   # saiu junto com outro item
            Write-Host "Removendo $($item.Nome)..."
            try {
                $codigo = Invoke-Desinstalacao $item
                if (@(3010, 1641) -contains $codigo) { $reiniciar = $true }
                elseif (@(0, 1605) -notcontains $codigo) { throw "a desinstalação terminou com o código $codigo" }
            }
            catch {
                $falhas++
                Write-Host "  Erro: $($_.Exception.Message)" -ForegroundColor Red
            }
        }

        if ($falhas) {
            Write-Host 'As pastas de configuração ficaram, porque alguma desinstalação falhou.' -ForegroundColor Yellow
        }
        else {
            foreach ($pasta in $pastas) {
                if (-not (Test-Path -LiteralPath $pasta.Caminho)) { continue }
                try { Remove-PastaSemAtalhos $pasta.Base $pasta.Caminho; Write-Host "Apagada: $($pasta.Caminho)" }
                catch { $falhas++; Write-Host "Não deu para apagar $($pasta.Caminho) : $($_.Exception.Message)" -ForegroundColor Red }
            }
        }

        Write-Host ''
        if ($falhas) { Write-Host "Terminou com $falhas falha(s). O motivo está acima." -ForegroundColor Red }
        else { Write-Host "OpenVPN removido de $env:COMPUTERNAME." -ForegroundColor Green }
        if ($pastasPerfil.Count) { Write-Host "Ficaram $($pastasPerfil.Count) pasta(s) do OpenVPN no perfil dos usuários, listadas acima." -ForegroundColor Yellow }
        if ($reiniciar) { Write-Host 'O Windows pede para reiniciar, para terminar de tirar o driver de rede. Reinicie quando puder.' -ForegroundColor Yellow }
    }
    catch {
        Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
    }

    # ------------------------------------------------------------------------------------------------------------
    # Parte forticlient - FortiClient VPN no Windows: confere se há algum FortiClient instalado, de qualquer versão, e
    # instala o FortiClient VPN sem janela se não houver nenhum.
    #
    # Uso, num PowerShell (mostra a situação e pede o link; se não for administrador, abre na hora uma janela de
    # administrador):
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte forticlient
    #
    # Sem perguntas, com parâmetros:
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte forticlient -Instalador "https://drive.google.com/file/d/<id>/view"
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte forticlient -Verificar
    #
    # Parâmetros:
    #   -Instalador         instalador do FortiClient VPN (FortiClientVPNSetup_<versão>_x64.exe): o link de
    #                       compartilhamento do arquivo no Google Drive, outra URL https ou o caminho do arquivo já baixado.
    #   -Verificar          só mostra se há FortiClient instalado.
    #   -IgnorarAssinatura  instala mesmo sem a assinatura digital da Fortinet. Só depois de conferir o arquivo.
    #
    # O que faz:
    #   - procura no Painel de Controle qualquer programa com nome FortiClient: o FortiClient VPN ou o completo, de
    #     qualquer versão. Se achar, não mexe em nada: não atualiza nem troca um pelo outro;
    #   - se não achar, baixa o instalador, confere a assinatura digital da Fortinet e instala sem janela;
    #   - se o Windows pedir para reiniciar, avisa e não reinicia sozinho.
    #   A conexão da VPN não é criada aqui: ela leva a chave compartilhada, que não pode ir num repositório público.
    #
    # O link de download direto do Google Drive não é documentado pelo Google e pode mudar. Se mudar, o script avisa que
    # veio uma página, e não o instalador.
    $Codigos['forticlient'] = {
    [CmdletBinding()]
    param(
        [string] $Instalador,
        [switch] $Verificar,
        [switch] $IgnorarAssinatura
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $UrlScript = 'https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/forticlient.ps1'
    $Interativo = ($PSBoundParameters.Count -eq 0)

    function Test-Administrador {
        $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
        (New-Object Security.Principal.WindowsPrincipal $identidade).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Sem administrador, abre na hora uma janela de administrador com o mesmo comando e os mesmos parâmetros.
    function Start-Administrador($Parametros) {
        $argumentos = @(foreach ($item in $Parametros.GetEnumerator()) {
            $valor = $item.Value
            if ($valor -is [switch]) { if ($valor.IsPresent) { "-$($item.Key)" } }
            elseif ($valor -is [array]) { "-$($item.Key) " + (@($valor | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',') }
            else { "-$($item.Key) '" + ("$valor" -replace "'", "''") + "'" }
        })
        $comando = if ($argumentos.Count) { "& ([scriptblock]::Create((irm '$UrlScript'))) $($argumentos -join ' ')" }
                   else { "irm '$UrlScript' | iex" }
        Write-Warning 'É preciso um PowerShell de administrador. Abrindo uma janela de administrador: aceite o aviso do Windows.'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $comando)
        }
        catch { Write-Host 'Sem a permissão de administrador, nada foi feito.' -ForegroundColor Red }
    }

    function Read-SimNao([string] $Pergunta, [bool] $Padrao = $true) {
        $opcoes = if ($Padrao) { '[S/n]' } else { '[s/N]' }
        while ($true) {
            $resposta = (Read-Host "$Pergunta $opcoes").Trim().ToLower()
            if ($resposta -eq '') { return $Padrao }
            if (@('s', 'sim') -contains $resposta) { return $true }
            if (@('n', 'nao', 'não') -contains $resposta) { return $false }
        }
    }

    # Qualquer FortiClient, de qualquer versão: o FortiClient VPN gratuito aparece como "FortiClient VPN", e o
    # completo como "FortiClient".
    function Get-FortiClient {
        $chaves = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        Get-ItemProperty -Path $chaves -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -like 'FortiClient*' }
    }

    function Show-Situacao {
        $instalados = @(Get-FortiClient)
        if (-not $instalados.Count) { Write-Host 'Situação: nenhum FortiClient instalado.'; return }
        foreach ($item in $instalados) { Write-Host "Situação: $($item.DisplayName) $($item.DisplayVersion) instalado." }
    }

    function ConvertTo-UrlDownload([string] $Url) {
        # O link de compartilhamento do Google Drive vira o link de download direto. Para um arquivo grande como este,
        # o drive.google.com/uc devolve a página "não foi possível verificar se há vírus"; o drive.usercontent com
        # confirm=t entrega o arquivo. Outras URLs ficam como estão.
        if ($Url -match '^https://drive\.google\.com/drive/(u/\d+/)?folders/') {
            throw 'Esse é o link de uma pasta do Google Drive. Use o link do arquivo do instalador.'
        }
        $id = $null
        if ($Url -match '^https://drive\.google\.com/file/d/([\w-]+)') { $id = $Matches[1] }
        elseif ($Url -match '^https://drive\.(usercontent\.)?google\.com/[^?]*\?(.*&)?id=([\w-]+)') { $id = $Matches[3] }
        if ($id) { return "https://drive.usercontent.google.com/download?id=$id&export=download&confirm=t" }
        $Url
    }

    function Test-Executavel([string] $Caminho) {
        # Pelo começo do arquivo ("MZ"), não pela extensão.
        $inicio = New-Object byte[] 2
        $leitor = [IO.File]::OpenRead($Caminho)
        try { $lidos = $leitor.Read($inicio, 0, 2) } finally { $leitor.Dispose() }
        ($lidos -eq 2 -and $inicio[0] -eq 0x4D -and $inicio[1] -eq 0x5A)
    }

    function Get-Instalador([string] $Origem, [string] $Pasta) {
        if ($Origem -notmatch '^https://') {
            if ($Origem -match '^\w+://') { throw 'Use uma URL https ou o caminho do arquivo.' }
            if (-not (Test-Path -LiteralPath $Origem -PathType Leaf)) { throw "Não achei o instalador em $Origem." }
            return (Resolve-Path -LiteralPath $Origem).Path
        }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $destino = Join-Path $Pasta 'FortiClientVPNSetup.exe'
        $url = ConvertTo-UrlDownload $Origem
        Write-Host 'Baixando o instalador do FortiClient VPN...'
        for ($tentativa = 1; ; $tentativa++) {
            try { Invoke-WebRequest -Uri $url -OutFile $destino -UseBasicParsing }
            catch { throw "Não consegui baixar o instalador: $($_.Exception.Message)" }
            if (Test-Executavel $destino) { break }

            # Veio uma página. Se for o aviso do Google Drive de arquivo grande, segue o "Fazer o download mesmo assim".
            $pagina = Get-Content -LiteralPath $destino -Raw -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $destino -Force
            $url = $null
            if ($tentativa -eq 1 -and "$pagina" -match '<form[^>]*id="download-form"[^>]*action="(https://[^"]+)"') {
                $acao = [Net.WebUtility]::HtmlDecode($Matches[1])
                $campos = @([regex]::Matches($pagina, '<input[^>]*type="hidden"[^>]*name="([^"]+)"[^>]*value="([^"]*)"') |
                    ForEach-Object { '{0}={1}' -f $_.Groups[1].Value, [uri]::EscapeDataString([Net.WebUtility]::HtmlDecode($_.Groups[2].Value)) })
                if ($campos.Count) { $url = $acao + '?' + ($campos -join '&') }
            }
            if (-not $url) {
                throw 'Veio uma página, e não o instalador. No Google Drive, confira se o arquivo está compartilhado com "Qualquer pessoa com o link".'
            }
        }
        $tamanho = (Get-Item -LiteralPath $destino).Length
        Write-Host ('Baixado: {0:N0} MB.' -f ($tamanho / 1MB))
        $destino
    }

    function Test-Assinatura([string] $Caminho) {
        $assinatura = Get-AuthenticodeSignature -FilePath $Caminho
        $assinante = ''
        if ($assinatura.SignerCertificate) { $assinante = $assinatura.SignerCertificate.Subject }
        if ($assinatura.Status -eq 'Valid' -and $assinante -match '(^|,\s*)O="?Fortinet') {
            Write-Host "Assinatura digital da Fortinet conferida ($($assinatura.SignerCertificate.GetNameInfo('SimpleName', $false)))."
            return
        }
        $motivo = "status $($assinatura.Status), assinante '$assinante'"
        if (-not $IgnorarAssinatura) {
            throw "A assinatura do instalador não confere ($motivo). Confira o arquivo e, se estiver certo, rode de novo com -IgnorarAssinatura."
        }
        Write-Warning "Instalando sem a assinatura da Fortinet ($motivo), como pedido."
    }

    function Invoke-Instalacao([string] $Origem) {
        $antes = @(Get-FortiClient)
        if ($antes.Count) {
            foreach ($item in $antes) {
                Write-Host "$($item.DisplayName) $($item.DisplayVersion) já está instalado. Nada a fazer." -ForegroundColor Green
            }
            return
        }
        if (-not $Origem) { throw 'Nenhum FortiClient instalado. Informe -Instalador com o link do instalador do FortiClient VPN.' }

        # Pasta nova, com nome aleatório, para o instalador baixado.
        $pasta = Join-Path $env:TEMP ('forticlient-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $pasta -Force | Out-Null
        try {
            $exe = Get-Instalador $Origem $pasta
            Test-Assinatura $exe
            $info = (Get-Item -LiteralPath $exe).VersionInfo
            Write-Host "Instalador: $($info.ProductName) $($info.ProductVersion). SHA-256: $((Get-FileHash -Algorithm SHA256 -LiteralPath $exe).Hash)"

            Write-Host 'Instalando o FortiClient VPN, sem janela. Pode levar alguns minutos...'
            # Sem -Wait: ele espera também os programas que o instalador deixa abertos, e o script ficaria parado.
            $processo = Start-Process -FilePath $exe -ArgumentList '/quiet', '/norestart' -PassThru
            $null = $processo.Handle   # guarda o processo, para o código de saída ficar disponível
            $processo.WaitForExit()
            $codigo = $processo.ExitCode
            if (@(0, 3010, 1641) -notcontains $codigo) { throw "A instalação terminou com o código $codigo." }

            # O instalador pode terminar um pouco antes de o programa aparecer no Painel de Controle.
            $instalados = @()
            for ($i = 0; $i -lt 40; $i++) {
                $instalados = @(Get-FortiClient)
                if ($instalados.Count) { break }
                Start-Sleep -Seconds 3
            }
            if (-not $instalados.Count) { throw 'O instalador terminou, mas o FortiClient não aparece no Painel de Controle.' }

            Write-Host ''
            foreach ($item in $instalados) {
                Write-Host "$($item.DisplayName) $($item.DisplayVersion) instalado em $env:COMPUTERNAME, em $(Get-Date -Format 'dd/MM/yyyy HH:mm')." -ForegroundColor Green
            }
            if ($codigo -ne 0) { Write-Warning 'O Windows pede para reiniciar o computador para concluir. Reinicie quando puder.' }
            Write-Host 'Falta criar a conexão da VPN, pelo manual do FortiClient, a partir de "Abrir o FortiClient".'
        }
        finally {
            Remove-Item -LiteralPath $pasta -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # ------------------------------------------------------------ Início

    try {
        # Só olhar não precisa de administrador.
        if ($Verificar) { Show-Situacao; return }

        # Para instalar: sem administrador, não faz nada aqui e abre uma janela de administrador.
        if (-not (Test-Administrador)) { Start-Administrador $PSBoundParameters; return }

        if (-not $Interativo) { Invoke-Instalacao $Instalador; return }

        Write-Host ''
        Write-Host 'FortiClient VPN' -ForegroundColor Cyan
        Show-Situacao
        if (@(Get-FortiClient).Count) { Write-Host 'Nada a fazer.'; return }
        $origem = ''
        while (-not $origem) { $origem = (Read-Host 'Link do instalador do FortiClient VPN (do Google Drive, o link de compartilhamento)').Trim().Trim('"') }
        if (Read-SimNao 'Instalar agora?') { Invoke-Instalacao $origem }
        else { Write-Host 'Nada feito.' }
    }
    catch {
        Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
    }

    # ------------------------------------------------------------------------------------------------------------
    # Parte glpi-agent - GLPI Agent no Windows, para mandar o inventário do computador a um servidor GLPI.
    #
    # Uso, num PowerShell (se não for administrador, o script abre na hora uma janela de administrador):
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte glpi-agent
    #
    # Sem perguntas, com parâmetros:
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte glpi-agent -Servidor "https://glpi.exemplo.com/" -Tag CLIENTE
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte glpi-agent -Remover
    #
    # Parâmetros:
    #   -Servidor           URL https do GLPI que recebe o inventário. Pela documentação do GLPI Agent:
    #                         GLPI 10 ou 11, inventário nativo (sem plugin): a raiz do GLPI, como https://glpi.exemplo.com/
    #                         GLPI 10 com o plugin GlpiInventory: https://glpi.exemplo.com/marketplace/glpiinventory/
    #                         GLPI 11 com o plugin GlpiInventory: https://glpi.exemplo.com/plugins/glpiinventory/
    #   -Tag                etiqueta do inventário. Uma regra no GLPI usa a etiqueta para pôr o computador na entidade certa.
    #   -Versao             versão do GLPI Agent a baixar (padrão: 1.21).
    #   -MsiPath            instalador já baixado.
    #   -IgnorarAssinatura  instala mesmo sem a assinatura digital da Teclib. Só depois de conferir o arquivo.
    #   -Remover            desinstala o GLPI Agent e apaga a configuração dele.
    #
    # O que a instalação faz:
    #   - baixa o MSI de 64 bits do GitHub do projeto (glpi-project/glpi-agent), confere o SHA-256 e a assinatura da Teclib;
    #   - instala o agente como serviço do Windows ("glpi-agent"), só com a tarefa de inventário, que é o padrão;
    #   - desliga o servidor HTTP do agente (porta 62354), que não é necessário para mandar o inventário;
    #   - manda o primeiro inventário logo depois de instalar. Os seguintes seguem a frequência configurada no GLPI.
    #   Rodar de novo com outro -Servidor ou -Tag reconfigura o agente.
    $Codigos['glpi-agent'] = {
    [CmdletBinding()]
    param(
        [string] $Servidor,
        [string] $Tag = '',
        [string] $Versao = '1.21',
        [string] $MsiPath,
        [switch] $IgnorarAssinatura,
        [switch] $Remover
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $UrlScript = 'https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/glpi-agent.ps1'
    $NomeServico = 'glpi-agent'
    $ChaveConfiguracao = 'HKLM:\SOFTWARE\GLPI-Agent'
    $Interativo = ($PSBoundParameters.Count -eq 0)

    # SHA-256 conferido do MSI de 64 bits de cada versão. Para outra versão, o script usa o arquivo .sha256 publicado
    # junto, que só protege contra download corrompido. Ao atualizar a versão padrão, acrescentar o hash aqui.
    $HashesConhecidos = @{
        '1.21' = '152BD777ABC5A6D0E8A1F163AF25C6B8C166F47895D115076B480863A5F0DE6C'
    }

    function Test-Administrador {
        $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
        (New-Object Security.Principal.WindowsPrincipal $identidade).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Sem administrador, abre na hora uma janela de administrador com o mesmo comando e os mesmos parâmetros.
    function Start-Administrador($Parametros) {
        $argumentos = @(foreach ($item in $Parametros.GetEnumerator()) {
            $valor = $item.Value
            if ($valor -is [switch]) { if ($valor.IsPresent) { "-$($item.Key)" } }
            elseif ($valor -is [array]) { "-$($item.Key) " + (@($valor | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',') }
            else { "-$($item.Key) '" + ("$valor" -replace "'", "''") + "'" }
        })
        $comando = if ($argumentos.Count) { "& ([scriptblock]::Create((irm '$UrlScript'))) $($argumentos -join ' ')" }
                   else { "irm '$UrlScript' | iex" }
        Write-Warning 'É preciso um PowerShell de administrador. Abrindo uma janela de administrador: aceite o aviso do Windows.'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $comando)
        }
        catch { Write-Host 'Sem a permissão de administrador, nada foi feito.' -ForegroundColor Red }
    }

    function Read-SimNao([string] $Pergunta, [bool] $Padrao = $true) {
        $opcoes = if ($Padrao) { '[S/n]' } else { '[s/N]' }
        while ($true) {
            $resposta = (Read-Host "$Pergunta $opcoes").Trim().ToLower()
            if ($resposta -eq '') { return $Padrao }
            if (@('s', 'sim') -contains $resposta) { return $true }
            if (@('n', 'nao', 'não') -contains $resposta) { return $false }
        }
    }

    function Test-Servidor([string] $Url) { $Url -match '^https://[^\s"]+$' }
    function Test-Tag([string] $Texto) { $Texto -match '^[\w.-]*$' }

    function Get-Instalado([string] $Nome) {
        $chaves = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        Get-ItemProperty -Path $chaves -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $Nome }
    }

    function Show-Situacao {
        $instalados = @(Get-Instalado 'GLPI Agent*')
        if (-not $instalados.Count) { Write-Host 'Situação: GLPI Agent não instalado.'; return }
        foreach ($item in $instalados) { Write-Host "Situação: $($item.DisplayName) $($item.DisplayVersion) instalado." }
        $servico = Get-Service -Name $NomeServico -ErrorAction SilentlyContinue
        if ($servico) { Write-Host "Serviço $($servico.Name): $($servico.Status)." }
        $config = Get-ItemProperty -Path $ChaveConfiguracao -ErrorAction SilentlyContinue
        if ($config) { Write-Host "Servidor: $($config.server). Etiqueta: $($config.tag)." }
    }

    function Get-Instalador {
        if ($MsiPath) { return (Resolve-Path -LiteralPath $MsiPath).Path }
        if (-not [Environment]::Is64BitOperatingSystem) { throw 'Este script instala só a versão de 64 bits do GLPI Agent.' }
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $nome = "GLPI-Agent-$Versao-x64.msi"
        $base = "https://github.com/glpi-project/glpi-agent/releases/download/$Versao"
        $destino = Join-Path $env:TEMP $nome
        Write-Host "Baixando $nome..."
        Invoke-WebRequest -Uri "$base/$nome" -OutFile $destino -UseBasicParsing

        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $destino).Hash
        Write-Host "SHA-256 do instalador: $hash"
        $esperado = $HashesConhecidos[$Versao]
        if (-not $esperado) {
            $resposta = Invoke-WebRequest -Uri "$base/glpi-agent-$Versao.sha256" -UseBasicParsing
            $lista = if ($resposta.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($resposta.Content) } else { [string] $resposta.Content }
            $linha = ($lista -split "`n") | Where-Object { $_ -match "\s\*?$([regex]::Escape($nome))\s*$" } | Select-Object -First 1
            if ($linha) { $esperado = ($linha -split '\s+')[0] }
            Write-Warning "Versão $Versao sem hash conferido no script: comparando com o arquivo .sha256 do próprio GitHub."
        }
        if (-not $esperado -or $hash -ne $esperado.ToUpper()) {
            Remove-Item -LiteralPath $destino -Force
            throw "O SHA-256 do instalador não confere com o esperado ($esperado)."
        }
        Write-Host 'SHA-256 conferido.'
        $destino
    }

    function Test-Instalador([string] $Caminho) {
        $assinatura = Get-AuthenticodeSignature -FilePath $Caminho
        $assinante = ''
        if ($assinatura.SignerCertificate) { $assinante = $assinatura.SignerCertificate.Subject }
        if ($assinatura.Status -eq 'Valid' -and $assinante -match 'TECLIB') {
            Write-Host 'Assinatura digital da Teclib conferida.'
            return
        }
        $motivo = "status $($assinatura.Status), assinante '$assinante'"
        if (-not $IgnorarAssinatura) {
            throw "A assinatura do instalador não confere ($motivo). Confira o arquivo e, se estiver certo, rode de novo com -IgnorarAssinatura."
        }
        Write-Warning "Instalando sem a assinatura da Teclib ($motivo), como pedido."
    }

    function Invoke-Msiexec([string] $Argumentos) {
        $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList $Argumentos -Wait -PassThru
        $p.ExitCode
    }

    function Invoke-Instalacao([string] $Url, [string] $Etiqueta) {
        if (@(Get-Instalado 'FusionInventory Agent*').Count) {
            throw 'O FusionInventory Agent está instalado. Remova-o antes: a documentação do GLPI Agent pede isso.'
        }
        $msi = Get-Instalador
        Test-Instalador $msi

        $log = Join-Path $env:TEMP 'glpi-agent-instalacao.log'
        $argumentos = "/i `"$msi`" /quiet /norestart /l*v `"$log`" SERVER=`"$Url`" TAG=`"$Etiqueta`" " +
            'EXECMODE=1 RUNNOW=1 NO_HTTPD=1 ADD_FIREWALL_EXCEPTION=0'
        # Mesma versão já instalada: o MSI só aplica a configuração nova com REINSTALL (documentação do GLPI Agent).
        $atual = @(Get-Instalado 'GLPI Agent*') | Select-Object -First 1
        if ($atual -and "$($atual.DisplayVersion)" -like "$Versao*" -and -not $MsiPath) { $argumentos += ' REINSTALL=feat_AGENT' }

        Write-Host 'Instalando o GLPI Agent...'
        $codigo = Invoke-Msiexec $argumentos
        if (@(0, 3010, 1641) -notcontains $codigo) {
            throw "A instalação terminou com o código $codigo. Detalhes em $log."
        }
        if ($codigo -ne 0) { Write-Warning 'O Windows pede para reiniciar o computador para concluir.' }

        $servico = $null
        for ($i = 0; $i -lt 15 -and -not ($servico -and $servico.Status -eq 'Running'); $i++) {
            Start-Sleep -Seconds 2
            $servico = Get-Service -Name $NomeServico -ErrorAction SilentlyContinue
        }
        if (-not $servico -or $servico.Status -ne 'Running') {
            throw "O serviço $NomeServico não ficou rodando. Detalhes em $log."
        }
        Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
        if (-not $MsiPath) { Remove-Item -LiteralPath $msi -Force -ErrorAction SilentlyContinue }

        Write-Host ''
        Write-Host "GLPI Agent instalado em $env:COMPUTERNAME, em $(Get-Date -Format 'dd/MM/yyyy HH:mm')." -ForegroundColor Green
        Write-Host "Servidor: $Url. Etiqueta: $Etiqueta."
        Write-Host 'O primeiro inventário já foi enviado. Confira no GLPI, em alguns minutos, se o computador apareceu.'
    }

    function Invoke-Remocao {
        $instalados = @(Get-Instalado 'GLPI Agent*')
        foreach ($item in $instalados) {
            $codigo = $item.PSChildName
            if ($codigo -notmatch '^\{[0-9A-Fa-f-]{36}\}$') {
                throw "Não achei o código MSI de '$($item.DisplayName)'. Remova pelo Painel de Controle e rode de novo."
            }
            Write-Host "Removendo $($item.DisplayName) $($item.DisplayVersion)..."
            $saida = Invoke-Msiexec "/x $codigo /quiet /norestart"
            if (@(0, 1605, 3010) -notcontains $saida) { throw "A desinstalação terminou com o código $saida." }
        }
        if (Test-Path -Path $ChaveConfiguracao) { Remove-Item -Path $ChaveConfiguracao -Recurse -Force }
        Write-Host ''
        Write-Host "GLPI Agent removido de $env:COMPUTERNAME em $(Get-Date -Format 'dd/MM/yyyy HH:mm')." -ForegroundColor Green
        Write-Host 'O computador continua no GLPI até ser apagado lá.'
    }

    # ------------------------------------------------------------ Início

    try {
        # Primeiro de tudo: sem administrador, não faz nada aqui e abre uma janela de administrador.
        if (-not (Test-Administrador)) { Start-Administrador $PSBoundParameters; return }

        if (-not $Interativo) {
            if ($Remover) { Invoke-Remocao; return }
            if (-not (Test-Servidor $Servidor)) { throw 'Informe -Servidor com a URL https do GLPI.' }
            if (-not (Test-Tag $Tag)) { throw 'A etiqueta aceita só letras, números, ponto, hífen e sublinhado.' }
            Invoke-Instalacao -Url $Servidor -Etiqueta $Tag
            return
        }

        Write-Host ''
        Write-Host 'GLPI Agent - inventário' -ForegroundColor Cyan
        Show-Situacao
        Write-Host ''
        Write-Host '1) Instalar ou reconfigurar'
        Write-Host '2) Remover'
        Write-Host '0) Sair'
        switch ((Read-Host 'Escolha').Trim()) {
            '1' {
                $url = ''
                while (-not (Test-Servidor $url)) { $url = (Read-Host 'URL https do GLPI').Trim().Trim('"') }
                $etiqueta = $null
                while ($null -eq $etiqueta -or -not (Test-Tag $etiqueta)) { $etiqueta = (Read-Host 'Etiqueta (vazio para nenhuma)').Trim() }
                Write-Host ''
                Write-Host "Servidor: $url. Etiqueta: $etiqueta."
                if (Read-SimNao 'Instalar agora?') { Invoke-Instalacao -Url $url -Etiqueta $etiqueta }
            }
            '2' {
                if (Read-SimNao 'Remover o GLPI Agent deste computador?' $false) { Invoke-Remocao }
            }
            default { Write-Host 'Nada feito.' }
        }
    }
    catch {
        Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
    }

    # ------------------------------------------------------------------------------------------------------------
    # Parte papel-de-parede - papel de parede padrão em todos os usuários de um computador Windows, sem AD,
    # buscado de uma URL e atualizado sozinho quando a imagem muda.
    #
    # Uso, num PowerShell (se não for administrador, o script abre na hora uma janela de administrador):
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte papel-de-parede
    #
    # Sem perguntas, com parâmetros:
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte papel-de-parede -Imagem "https://drive.google.com/file/d/<id>/view" -Bloquear
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte papel-de-parede -Remover
    #
    # Parâmetros:
    #   -Imagem    URL https de um JPG, PNG ou BMP. Aceita o link de compartilhamento de um arquivo do Google Drive
    #              compartilhado com "Qualquer pessoa com o link": o script tira dele o link de download.
    #   -Estilo    Preencher (padrão), Ajustar, Esticar, Centralizar, LadoALado ou Estender.
    #   -Bloquear  aplica como política: o usuário não consegue trocar o papel de parede.
    #              Sem ele, a imagem vira o papel de parede atual e o usuário pode trocar até a imagem mudar.
    #   -Horarios  horários do dia em que a imagem é conferida (padrão: 08:00, 12:00 e 16:00).
    #   -Remover   tira a tarefa, a política e a imagem, e volta para o papel de parede padrão do Windows.
    #
    # O que o script faz:
    #   - grava a URL e as opções em HKLM\SOFTWARE\PapelDeParede;
    #   - grava o atualizar.ps1 em C:\Program Files\PapelDeParede, onde só administradores escrevem, e cria a tarefa
    #     agendada "PapelDeParede", que roda o atualizar.ps1 como SYSTEM 15 minutos depois de o computador ligar e nos
    #     -Horarios. Se o computador estava desligado ou em repouso num horário, ela roda quando ele voltar;
    #   - o atualizar.ps1 baixa a imagem e, se ela mudou, grava o papel de parede em todos os perfis do computador e no
    #     perfil padrão, que vale para usuários novos, e atualiza a tela de quem está conectado. Se o download falhar
    #     ou não vier uma imagem, nada muda. O registro de cada execução fica em atualizar.log, na mesma pasta.
    #
    # Para trocar a imagem em todos os computadores, troque o arquivo na URL sem mudar o link. No Google Drive, envie a
    # imagem nova como nova versão do mesmo arquivo (Gerenciar versões). Um arquivo novo tem outro link.
    #
    # A tela de bloqueio não entra: no Windows Pro, a política que fixa a imagem dela é só do Enterprise e do Education.
    # O link de download direto do Google Drive não é documentado pelo Google e pode mudar. Se mudar, o atualizar.ps1
    # registra o erro no log e mantém o papel de parede atual.
    $Codigos['papel-de-parede'] = {
    [CmdletBinding()]
    param(
        [string] $Imagem,
        [ValidateSet('Preencher', 'Ajustar', 'Esticar', 'Centralizar', 'LadoALado', 'Estender')]
        [string] $Estilo = 'Preencher',
        [switch] $Bloquear,
        [ValidatePattern('^([01]\d|2[0-3]):[0-5]\d$')]
        [string[]] $Horarios = @('08:00', '12:00', '16:00'),
        [switch] $Remover
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $UrlScript = 'https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/papel-de-parede.ps1'
    $Pasta = Join-Path $env:ProgramFiles 'PapelDeParede'
    $Atualizador = Join-Path $Pasta 'atualizar.ps1'
    $Log = Join-Path $Pasta 'atualizar.log'
    $ChaveRegistro = 'HKLM:\SOFTWARE\PapelDeParede'
    $NomeTarefa = 'PapelDeParede'
    $PowerShellExe = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $Interativo = ($PSBoundParameters.Count -eq 0)

    # ---------------------------------------------------------------- atualizar.ps1
    # Gravado no computador pelo instalador e rodado pela tarefa agendada, como SYSTEM.
    $CodigoAtualizador = @'
# atualizar.ps1 - gravado pelo papel-de-parede.ps1 e rodado pela tarefa agendada "PapelDeParede", como SYSTEM.
# Baixa a imagem da URL gravada em HKLM\SOFTWARE\PapelDeParede e, se ela mudou, aplica em todos os perfis.
#   -Origem, -Estilo e -Bloqueado  usam estes valores no lugar dos gravados, e os gravam se a aplicação der certo.
#   -Forcar                        aplica mesmo se a imagem não mudou.
#   -Remover                       tira o papel de parede e a política de todos os perfis.
param(
    [string] $Origem,
    [string] $Estilo,
    [int] $Bloqueado = -1,
    [switch] $Forcar,
    [switch] $Remover
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Pasta = $PSScriptRoot
$ChaveRegistro = 'HKLM:\SOFTWARE\PapelDeParede'
$Log = Join-Path $Pasta 'atualizar.log'
$PadraoWindows = Join-Path $env:windir 'Web\Wallpaper\Windows\img0.jpg'

# Control Panel\Desktop: WallpaperStyle e TileWallpaper. Política: WallpaperStyle de 0 a 5.
$Estilos = @{
    'Preencher'   = @{ Estilo = '10'; LadoALado = '0'; Politica = '4' }
    'Ajustar'     = @{ Estilo = '6';  LadoALado = '0'; Politica = '3' }
    'Esticar'     = @{ Estilo = '2';  LadoALado = '0'; Politica = '2' }
    'Centralizar' = @{ Estilo = '0';  LadoALado = '0'; Politica = '0' }
    'LadoALado'   = @{ Estilo = '0';  LadoALado = '1'; Politica = '1' }
    'Estender'    = @{ Estilo = '22'; LadoALado = '0'; Politica = '5' }
}

function Write-Log([string] $Texto) {
    $linha = '{0}  {1}' -f (Get-Date -Format 'dd/MM/yyyy HH:mm:ss'), $Texto
    Write-Host $linha
    try {
        if ((Test-Path -LiteralPath $Log) -and (Get-Item -LiteralPath $Log).Length -gt 512KB) {
            Move-Item -LiteralPath $Log -Destination "$Log.1" -Force
        }
        Add-Content -LiteralPath $Log -Value $linha -Encoding UTF8
    }
    catch { }
}

function ConvertTo-UrlDownload([string] $Url) {
    # O link de compartilhamento de um arquivo do Google Drive vira o link de download. Outras URLs ficam como estão.
    if ($Url -notmatch '^https://') { throw 'Use uma URL https.' }
    if ($Url -match '^https://drive\.google\.com/drive/(u/\d+/)?folders/') {
        throw 'Esse é o link de uma pasta do Google Drive. Use o link do arquivo da imagem.'
    }
    if ($Url -match '^https://docs\.google\.com/') {
        throw 'Esse é o link de um documento do Google. Use o link de um arquivo de imagem (JPG, PNG ou BMP).'
    }
    $id = $null
    if ($Url -match '^https://drive\.google\.com/file/d/([\w-]+)') { $id = $Matches[1] }
    elseif ($Url -match '^https://drive\.(usercontent\.)?google\.com/[^?]*\?(.*&)?id=([\w-]+)') { $id = $Matches[3] }
    if ($id) { return "https://drive.google.com/uc?export=download&id=$id" }
    return $Url
}

function Get-TipoImagem([byte[]] $Bytes) {
    # Pela assinatura do arquivo, não pela extensão.
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xD8 -and $Bytes[2] -eq 0xFF) { return 'jpg' }
    if ($Bytes.Length -ge 8 -and $Bytes[0] -eq 0x89 -and $Bytes[1] -eq 0x50 -and $Bytes[2] -eq 0x4E -and $Bytes[3] -eq 0x47) { return 'png' }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0x42 -and $Bytes[1] -eq 0x4D) { return 'bmp' }
    return $null
}

function Get-Imagem([string] $Url) {
    # Baixa para um arquivo temporário na pasta do script, onde só administradores e SYSTEM escrevem.
    $temporario = Join-Path $Pasta 'baixando.tmp'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    try { Invoke-WebRequest -Uri $Url -OutFile $temporario -UseBasicParsing -TimeoutSec 120 }
    catch { throw "Não consegui baixar a imagem: $($_.Exception.Message)" }

    $tamanho = (Get-Item -LiteralPath $temporario).Length
    if ($tamanho -gt 30MB) { Remove-Item -LiteralPath $temporario; throw 'A imagem passa de 30 MB.' }
    $inicio = New-Object byte[] 16
    $leitor = [IO.File]::OpenRead($temporario)
    try { $lidos = $leitor.Read($inicio, 0, 16) } finally { $leitor.Dispose() }
    $tipo = Get-TipoImagem $inicio[0..([Math]::Max($lidos, 1) - 1)]
    if (-not $tipo) {
        $texto = [Text.Encoding]::ASCII.GetString($inicio, 0, $lidos).TrimStart()
        Remove-Item -LiteralPath $temporario
        if ($texto.StartsWith('<')) {
            throw 'Veio uma página, e não a imagem. No Google Drive, confira se o arquivo está compartilhado com "Qualquer pessoa com o link".'
        }
        throw 'O arquivo baixado não é JPG, PNG nem BMP.'
    }
    $hash = (Get-FileHash -LiteralPath $temporario -Algorithm SHA256).Hash
    [pscustomobject]@{ Arquivo = $temporario; Tipo = $tipo; Hash = $hash; Tamanho = $tamanho }
}

function Get-Perfis {
    # Contas locais e de domínio (S-1-5-21) e do Entra ID (S-1-12-1), mais o perfil padrão.
    $lista = @(foreach ($item in Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList') {
        $sid = $item.PSChildName
        if ($sid -notmatch '^S-1-(5-21|12-1)-') { continue }
        $caminho = (Get-ItemProperty -LiteralPath $item.PSPath -ErrorAction SilentlyContinue).ProfileImagePath
        if ($caminho) { [pscustomobject]@{ Nome = Split-Path $caminho -Leaf; Sid = $sid; Caminho = $caminho } }
    })
    $padrao = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList').Default
    if (-not $padrao) { $padrao = Join-Path $env:SystemDrive 'Users\Default' }
    $lista + [pscustomobject]@{ Nome = 'perfil padrão (usuários novos)'; Sid = $null; Caminho = $padrao }
}

function Invoke-Reg([string[]] $Argumentos) {
    # Pelo Start-Process: no Windows PowerShell, a saída de erro de um programa com $ErrorActionPreference = 'Stop'
    # vira exceção, e aqui o código de saída basta.
    (Start-Process -FilePath 'reg.exe' -ArgumentList $Argumentos -Wait -PassThru -WindowStyle Hidden).ExitCode
}

function Invoke-EmCadaPerfil([scriptblock] $Acao) {
    # Roda a ação na raiz do registro de cada perfil: a já carregada, se o usuário está conectado,
    # ou o NTUSER.DAT carregado por alguns instantes.
    $pulados = 0
    foreach ($perfil in Get-Perfis) {
        $carregado = $perfil.Sid -and (Test-Path "Registry::HKEY_USERS\$($perfil.Sid)")
        if ($carregado) {
            & $Acao "Registry::HKEY_USERS\$($perfil.Sid)"
            continue
        }
        $dat = Join-Path $perfil.Caminho 'NTUSER.DAT'
        if (-not (Test-Path -LiteralPath $dat)) { continue }
        $temporaria = 'PapelDeParede_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        if ((Invoke-Reg @('load', "HKU\$temporaria", "`"$dat`"")) -ne 0) {
            Write-Log "Aviso: o perfil $($perfil.Nome) está em uso e foi pulado."
            $pulados++
            continue
        }
        try { & $Acao "Registry::HKEY_USERS\$temporaria" }
        finally {
            [gc]::Collect()
            [gc]::WaitForPendingFinalizers()
            if ((Invoke-Reg @('unload', "HKU\$temporaria")) -ne 0) {
                Write-Log "Aviso: não consegui descarregar o registro do perfil $($perfil.Nome). Reinicie o computador."
            }
        }
    }
    $pulados
}

function Set-Valor([string] $Chave, [string] $Nome, $Valor, [string] $Tipo = 'String') {
    if (-not (Test-Path -LiteralPath $Chave)) { New-Item -Path $Chave -Force | Out-Null }
    New-ItemProperty -LiteralPath $Chave -Name $Nome -Value $Valor -PropertyType $Tipo -Force | Out-Null
}

function Get-NomeConta([string] $Sid) {
    # O nome das contas do Windows muda com o idioma. Pelo SID, vale em qualquer um.
    (New-Object Security.Principal.SecurityIdentifier $Sid).Translate([Security.Principal.NTAccount]).Value
}

function Update-Sessoes {
    # Uma tarefa agendada para o grupo Usuários roda na sessão de cada usuário conectado e reaplica o papel de parede
    # que está no registro dele. Quem tem um papel de parede próprio fica com o mesmo.
    $codigo = @"
Add-Type -Namespace PapelDeParede -Name Api -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SystemParametersInfo(int a, int b, string c, int d);'
`$papel = (Get-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -ErrorAction SilentlyContinue).Wallpaper
if (`$null -ne `$papel) { [PapelDeParede.Api]::SystemParametersInfo(20, 0, `$papel, 3) | Out-Null }
"@
    $codificado = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($codigo))
    $nome = 'PapelDeParede-atualizar-tela'
    try {
        $acao = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -EncodedCommand $codificado"
        $principal = New-ScheduledTaskPrincipal -GroupId (Get-NomeConta 'S-1-5-32-545') -RunLevel Limited
        Register-ScheduledTask -TaskName $nome -Action $acao -Principal $principal -Force | Out-Null
        Start-ScheduledTask -TaskName $nome
        Start-Sleep -Seconds 8
    }
    catch { Write-Log 'Aviso: não consegui atualizar a tela de quem está conectado. Vale no próximo logon.' }
    finally { Unregister-ScheduledTask -TaskName $nome -Confirm:$false -ErrorAction SilentlyContinue }
}

function Invoke-Aplicacao($Baixada, [string] $NomeEstilo, [bool] $Bloqueio, [string] $Url) {
    # Nome com parte do hash: o Windows guarda uma cópia do papel de parede e só refaz quando o caminho muda.
    $arquivo = Join-Path $Pasta ('papel-de-parede-{0}.{1}' -f $Baixada.Hash.Substring(0, 8).ToLower(), $Baixada.Tipo)
    Move-Item -LiteralPath $Baixada.Arquivo -Destination $arquivo -Force
    $e = $Estilos[$NomeEstilo]
    $pulados = Invoke-EmCadaPerfil {
        param($raiz)
        Set-Valor "$raiz\Control Panel\Desktop" 'Wallpaper' $arquivo
        Set-Valor "$raiz\Control Panel\Desktop" 'WallpaperStyle' $e.Estilo
        Set-Valor "$raiz\Control Panel\Desktop" 'TileWallpaper' $e.LadoALado
        # Tira o modo apresentação de slides e o Windows Spotlight, que passariam por cima da imagem.
        Set-Valor "$raiz\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers" 'BackgroundType' 0 'DWord'
        $politica = "$raiz\Software\Microsoft\Windows\CurrentVersion\Policies\System"
        if ($Bloqueio) {
            Set-Valor $politica 'Wallpaper' $arquivo
            Set-Valor $politica 'WallpaperStyle' $e.Politica
        }
        elseif (Test-Path -LiteralPath $politica) {
            Remove-ItemProperty -LiteralPath $politica -Name 'Wallpaper', 'WallpaperStyle' -ErrorAction SilentlyContinue
        }
    }

    Set-Valor $ChaveRegistro 'Origem' $Url
    Set-Valor $ChaveRegistro 'Estilo' $NomeEstilo
    Set-Valor $ChaveRegistro 'Bloqueado' ([int] $Bloqueio) 'DWord'
    Set-Valor $ChaveRegistro 'Arquivo' $arquivo
    Set-Valor $ChaveRegistro 'Hash' $Baixada.Hash
    Set-Valor $ChaveRegistro 'Atualizado' (Get-Date -Format 'dd/MM/yyyy HH:mm')
    # Perfil pulado: força a próxima execução, para tentar de novo.
    Set-Valor $ChaveRegistro 'Pendente' ([int] ($pulados -gt 0)) 'DWord'

    Get-ChildItem -LiteralPath $Pasta -Filter 'papel-de-parede-*' -File |
        Where-Object { $_.FullName -ne $arquivo } | Remove-Item -Force
    Update-Sessoes

    $modo = if ($Bloqueio) { 'bloqueado' } else { 'o usuário pode trocar' }
    Write-Log "Aplicado: imagem $($Baixada.Tipo) de $([Math]::Round($Baixada.Tamanho / 1KB)) KB, SHA-256 $($Baixada.Hash), estilo $NomeEstilo, $modo."
}

function Invoke-Remocao {
    Invoke-EmCadaPerfil {
        param($raiz)
        $politica = "$raiz\Software\Microsoft\Windows\CurrentVersion\Policies\System"
        if (Test-Path -LiteralPath $politica) {
            Remove-ItemProperty -LiteralPath $politica -Name 'Wallpaper', 'WallpaperStyle' -ErrorAction SilentlyContinue
        }
        # Só volta ao padrão do Windows quem ainda usa a imagem deste script, para não ficar com a tela preta.
        $atual = (Get-ItemProperty -LiteralPath "$raiz\Control Panel\Desktop" -ErrorAction SilentlyContinue).Wallpaper
        if ($atual -and $atual.StartsWith($Pasta, [StringComparison]::OrdinalIgnoreCase)) {
            Set-Valor "$raiz\Control Panel\Desktop" 'Wallpaper' $PadraoWindows
            Set-Valor "$raiz\Control Panel\Desktop" 'WallpaperStyle' '10'
            Set-Valor "$raiz\Control Panel\Desktop" 'TileWallpaper' '0'
        }
    } | Out-Null
    Update-Sessoes
    Write-Log 'Papel de parede removido dos perfis.'
}

try {
    if ($Remover) { Invoke-Remocao; exit 0 }

    $config = Get-ItemProperty -Path $ChaveRegistro -ErrorAction SilentlyContinue
    if (-not $Origem) { $Origem = $config.Origem }
    if (-not $Estilo) { $Estilo = $config.Estilo }
    if (-not $Estilo -or -not $Estilos.ContainsKey($Estilo)) { $Estilo = 'Preencher' }
    if ($Bloqueado -lt 0) { $Bloqueado = [int] $config.Bloqueado }
    if (-not $Origem) { throw 'Nenhuma URL configurada. Rode o papel-de-parede.ps1 de novo.' }

    $mudouConfig = ($Origem -ne $config.Origem) -or ($Estilo -ne $config.Estilo) -or ($Bloqueado -ne [int] $config.Bloqueado)
    $baixada = Get-Imagem (ConvertTo-UrlDownload $Origem)
    $mesmaImagem = $config.Arquivo -and ($baixada.Hash -eq $config.Hash) -and (Test-Path -LiteralPath $config.Arquivo)
    if ($mesmaImagem -and -not $mudouConfig -and -not $Forcar -and [int] $config.Pendente -eq 0) {
        Remove-Item -LiteralPath $baixada.Arquivo
        Write-Log 'Sem mudança na imagem.'
        exit 0
    }
    Invoke-Aplicacao -Baixada $baixada -NomeEstilo $Estilo -Bloqueio ($Bloqueado -eq 1) -Url $Origem
    exit 0
}
catch {
    Write-Log "Erro: $($_.Exception.Message) Nada foi mudado."
    exit 1
}
'@

    # ---------------------------------------------------------------- instalador

    function Test-Administrador {
        $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
        (New-Object Security.Principal.WindowsPrincipal $identidade).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Sem administrador, abre na hora uma janela de administrador com o mesmo comando e os mesmos parâmetros.
    function Start-Administrador($Parametros) {
        $argumentos = @(foreach ($item in $Parametros.GetEnumerator()) {
            $valor = $item.Value
            if ($valor -is [switch]) { if ($valor.IsPresent) { "-$($item.Key)" } }
            elseif ($valor -is [array]) { "-$($item.Key) " + (@($valor | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',') }
            else { "-$($item.Key) '" + ("$valor" -replace "'", "''") + "'" }
        })
        $comando = if ($argumentos.Count) { "& ([scriptblock]::Create((irm '$UrlScript'))) $($argumentos -join ' ')" }
                   else { "irm '$UrlScript' | iex" }
        Write-Warning 'É preciso um PowerShell de administrador. Abrindo uma janela de administrador: aceite o aviso do Windows.'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $comando)
        }
        catch { Write-Host 'Sem a permissão de administrador, nada foi feito.' -ForegroundColor Red }
    }

    function Read-SimNao([string] $Pergunta, [bool] $Padrao = $true) {
        $opcoes = if ($Padrao) { '[S/n]' } else { '[s/N]' }
        while ($true) {
            $resposta = (Read-Host "$Pergunta $opcoes").Trim().ToLower()
            if ($resposta -eq '') { return $Padrao }
            if (@('s', 'sim') -contains $resposta) { return $true }
            if (@('n', 'nao', 'não') -contains $resposta) { return $false }
        }
    }

    function Get-NomeConta([string] $Sid) {
        (New-Object Security.Principal.SecurityIdentifier $Sid).Translate([Security.Principal.NTAccount]).Value
    }

    function Install-Atualizador {
        if (-not (Test-Path -LiteralPath $Pasta)) { New-Item -ItemType Directory -Path $Pasta | Out-Null }
        # Com BOM: o Windows PowerShell lê sem BOM como ANSI, e os acentos das mensagens se perdem.
        [IO.File]::WriteAllText($Atualizador, $CodigoAtualizador, (New-Object Text.UTF8Encoding $true))
    }

    function Invoke-Atualizador([string[]] $Argumentos) {
        # Num processo separado, como a tarefa agendada faz. A saída vai como mensagem (para a tela, ou para o log no
        # modo silencioso), e só o código de saída volta.
        & $PowerShellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Atualizador @Argumentos | ForEach-Object { Write-Host $_ }
        $LASTEXITCODE
    }

    function Register-Tarefa([string[]] $ListaHorarios) {
        $acao = New-ScheduledTaskAction -Execute $PowerShellExe `
            -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Atualizador`""
        $aoLigar = New-ScheduledTaskTrigger -AtStartup
        $aoLigar.Delay = 'PT15M'
        $gatilhos = @($aoLigar) + @($ListaHorarios | ForEach-Object {
            # Na hora do relógio do computador. O padrão do PowerShell grava em UTC, e com horário de verão mudaria.
            $diario = New-ScheduledTaskTrigger -Daily -At $_
            $diario.StartBoundary = (Get-Date $_).ToString('yyyy-MM-ddTHH:mm:ss')
            $diario
        })
        $principal = New-ScheduledTaskPrincipal -UserId (Get-NomeConta 'S-1-5-18') -LogonType ServiceAccount -RunLevel Highest
        $opcoes = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfNetworkAvailable -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 15)
        Register-ScheduledTask -TaskName $NomeTarefa -Action $acao -Trigger $gatilhos -Principal $principal `
            -Settings $opcoes -Description 'Confere a imagem do papel de parede padrão e aplica quando ela muda.' -Force | Out-Null
    }

    function Show-Situacao {
        $config = Get-ItemProperty -Path $ChaveRegistro -ErrorAction SilentlyContinue
        if (-not $config) { Write-Host 'Situação: papel de parede não configurado por este script.'; return }
        $modo = if ($config.Bloqueado -eq 1) { 'bloqueado' } else { 'o usuário pode trocar' }
        Write-Host "Situação: $($config.Origem)"
        Write-Host "  estilo $($config.Estilo), $modo, aplicado em $($config.Atualizado), conferido às $($config.Horarios)."
        $tarefa = Get-ScheduledTask -TaskName $NomeTarefa -ErrorAction SilentlyContinue
        if (-not $tarefa) { Write-Warning 'A tarefa agendada não existe: a imagem não é mais conferida.' }
        if (Test-Path -LiteralPath $Log) {
            Write-Host '  Últimas execuções:'
            Get-Content -LiteralPath $Log -Tail 3 -Encoding UTF8 | ForEach-Object { Write-Host "    $_" }
        }
    }

    function Invoke-Configuracao([string] $Url, [string] $NomeEstilo, [bool] $Bloqueio, [string[]] $ListaHorarios) {
        if ($Url -notmatch '^https://\S+$') { throw 'Informe uma URL https, como o link de compartilhamento do Google Drive.' }
        $novo = -not (Test-Path -Path $ChaveRegistro)
        Install-Atualizador
        Write-Host 'Baixando e aplicando a imagem...'
        $codigo = Invoke-Atualizador @('-Origem', $Url, '-Estilo', $NomeEstilo, '-Bloqueado', [string] [int] $Bloqueio, '-Forcar')
        if ($codigo -ne 0) {
            if ($novo) {
                Remove-Item -LiteralPath $Pasta -Recurse -Force -ErrorAction SilentlyContinue
                Remove-Item -Path $ChaveRegistro -Recurse -Force -ErrorAction SilentlyContinue
            }
            throw 'A imagem não foi aplicada (motivo acima). Nada foi instalado.'
        }
        Register-Tarefa $ListaHorarios
        New-ItemProperty -Path $ChaveRegistro -Name 'Horarios' -Value ($ListaHorarios -join ', ') -PropertyType String -Force | Out-Null
        Remove-ItemProperty -Path $ChaveRegistro -Name 'Horas' -ErrorAction SilentlyContinue

        $modo = if ($Bloqueio) { 'bloqueado: o usuário não consegue trocar' } else { 'o usuário pode trocar' }
        Write-Host ''
        Write-Host "Papel de parede configurado em $env:COMPUTERNAME, em $(Get-Date -Format 'dd/MM/yyyy HH:mm')." -ForegroundColor Green
        Write-Host "Estilo $NomeEstilo, $modo. A imagem é conferida 15 minutos depois de ligar o computador e às $($ListaHorarios -join ', ')."
        Write-Host 'Se a tela de algum usuário conectado não mudou, muda no próximo logon.'
    }

    function Invoke-Remocao {
        Unregister-ScheduledTask -TaskName $NomeTarefa -Confirm:$false -ErrorAction SilentlyContinue
        Install-Atualizador
        Write-Host 'Tirando dos perfis...'
        [void] (Invoke-Atualizador @('-Remover'))
        Remove-Item -LiteralPath $Pasta -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -Path $ChaveRegistro -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host ''
        Write-Host "Papel de parede removido de $env:COMPUTERNAME. Os usuários voltam a escolher o deles." -ForegroundColor Green
    }

    # ------------------------------------------------------------ Início

    try {
        # Primeiro de tudo: sem administrador, não faz nada aqui e abre uma janela de administrador.
        if (-not (Test-Administrador)) { Start-Administrador $PSBoundParameters; return }

        if (-not $Interativo) {
            if ($Remover) { Invoke-Remocao; return }
            if (-not $Imagem) { throw 'Informe -Imagem com a URL da imagem.' }
            Invoke-Configuracao -Url $Imagem -NomeEstilo $Estilo -Bloqueio $Bloquear.IsPresent -ListaHorarios $Horarios
            return
        }

        Write-Host ''
        Write-Host 'Papel de parede padrão' -ForegroundColor Cyan
        Show-Situacao
        Write-Host ''
        Write-Host '1) Configurar ou trocar o link'
        Write-Host '2) Conferir a imagem agora'
        Write-Host '3) Remover'
        Write-Host '0) Sair'
        switch ((Read-Host 'Escolha').Trim()) {
            '1' {
                $url = ''
                while (-not $url) { $url = (Read-Host 'Link da imagem (https; do Google Drive, o link de compartilhamento)').Trim().Trim('"') }
                $bloqueio = Read-SimNao 'Bloquear, para o usuário não trocar?'
                Write-Host ''
                $modo = if ($bloqueio) { 'bloqueado' } else { 'o usuário pode trocar' }
                Write-Host "Estilo Preencher, $modo, conferido ao ligar e às $($Horarios -join ', '). Vale para todos os usuários deste computador."
                if (Read-SimNao 'Aplicar agora?') { Invoke-Configuracao -Url $url -NomeEstilo 'Preencher' -Bloqueio $bloqueio -ListaHorarios $Horarios }
            }
            '2' {
                if (-not (Test-Path -Path $ChaveRegistro)) { Write-Host 'Nada configurado ainda: use a opção 1.'; return }
                Install-Atualizador
                [void] (Invoke-Atualizador @())
            }
            '3' {
                if (Read-SimNao 'Remover o papel de parede padrão deste computador?' $false) { Invoke-Remocao }
            }
            default { Write-Host 'Nada feito.' }
        }
    }
    catch {
        Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
    }

    # ------------------------------------------------------------------------------------------------------------
    # Parte tightvnc - TightVNC Server para assistência remota no Windows.
    #
    # Uso, num PowerShell (se não for administrador, o script abre na hora uma janela de administrador):
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte tightvnc
    #
    # Sem perguntas, com parâmetros:
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte tightvnc -PermitirDe 10.0.0.10-10.0.0.20 -GerarSenha
    #   & ([scriptblock]::Create((irm "https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/preparar-computador.ps1"))) -Parte tightvnc -Remover
    #
    # Parâmetros:
    #   -PermitirDe         IPs ou faixas (IP1-IP2) que podem conectar. Obrigatório para instalar sem perguntas.
    #   -GerarSenha         gera a senha de administração, de 8 caracteres, e mostra uma vez. Sem ele, o script pede.
    #   -OcultarSenha       gera a senha de administração e não mostra: ninguém fica sabendo, e os ajustes pela bandeja
    #                       ficam travados. Para mudar a configuração, rodar o script de novo. Serve para quando o
    #                       próprio usuário roda o script.
    #   -Versao             versão do TightVNC 2.8 a baixar (padrão: 2.8.91).
    #   -MsiPath            instalador já baixado.
    #   -IgnorarAssinatura  instala mesmo sem a assinatura digital da GlavSoft. Só depois de conferir o arquivo.
    #   -Remover            desinstala o TightVNC, apaga a configuração e tira as regras do firewall.
    #
    # O que a instalação faz:
    #   - instala só o servidor do TightVNC 2.8 (GPL), como serviço, removendo antes qualquer TightVNC instalado;
    #   - aceita conexão só dos endereços informados, no TightVNC e no firewall do Windows;
    #   - conexão sem senha: o usuário precisa aceitar cada conexão, sempre (30 segundos para responder, senão recusa);
    #   - senha de administração para os ajustes pelo ícone da bandeja, pedida a cada ajuste:
    #     o usuário não muda a configuração sem ela;
    #   - desliga o acesso pelo navegador (porta 5800) e mantém o ícone na bandeja.
    #
    # Sem senha de conexão, o que protege é a origem liberada e a confirmação do usuário. O VNC também não
    # criptografa a sessão: libere só endereços que chegam por VPN ou por uma rede confiável, e oriente os
    # usuários a só aceitar a conexão quando estiverem falando com o suporte.
    $Codigos['tightvnc'] = {
    [CmdletBinding()]
    param(
        [string[]] $PermitirDe,
        [switch] $GerarSenha,
        [switch] $OcultarSenha,
        [string] $Versao = '2.8.91',
        [string] $MsiPath,
        [switch] $IgnorarAssinatura,
        [switch] $Remover
    )

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'

    $UrlScript = 'https://raw.githubusercontent.com/marcelopsilva/scripts/refs/heads/main/setup.ps1'
    $NomeRegra = 'TightVNC - assistência remota'
    $PortaVnc = 5900
    $Interativo = ($PSBoundParameters.Count -eq 0)

    function Test-Administrador {
        $identidade = [Security.Principal.WindowsIdentity]::GetCurrent()
        (New-Object Security.Principal.WindowsPrincipal $identidade).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Sem administrador, abre na hora uma janela de administrador com o mesmo comando e os mesmos parâmetros.
    function Start-Administrador($Parametros) {
        $argumentos = @(foreach ($item in $Parametros.GetEnumerator()) {
            $valor = $item.Value
            if ($valor -is [switch]) { if ($valor.IsPresent) { "-$($item.Key)" } }
            elseif ($valor -is [array]) { "-$($item.Key) " + (@($valor | ForEach-Object { "'" + ("$_" -replace "'", "''") + "'" }) -join ',') }
            else { "-$($item.Key) '" + ("$valor" -replace "'", "''") + "'" }
        })
        $comando = if ($argumentos.Count) { "& ([scriptblock]::Create((irm '$UrlScript'))) $($argumentos -join ' ')" }
                   else { "irm '$UrlScript' | iex" }
        Write-Warning 'É preciso um PowerShell de administrador. Abrindo uma janela de administrador: aceite o aviso do Windows.'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs `
                -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-Command', $comando)
        }
        catch { Write-Host 'Sem a permissão de administrador, nada foi feito.' -ForegroundColor Red }
    }

    function Read-SimNao([string] $Pergunta, [bool] $Padrao = $true) {
        $opcoes = if ($Padrao) { '[S/n]' } else { '[s/N]' }
        while ($true) {
            $resposta = (Read-Host "$Pergunta $opcoes").Trim().ToLower()
            if ($resposta -eq '') { return $Padrao }
            if (@('s', 'sim') -contains $resposta) { return $true }
            if (@('n', 'nao', 'não') -contains $resposta) { return $false }
        }
    }

    function Test-Endereco([string] $Texto) {
        # Um IPv4 ("10.0.0.5") ou uma faixa ("10.0.0.10-10.0.0.20").
        $partes = $Texto.Split('-')
        if ($partes.Count -gt 2) { return $false }
        foreach ($parte in $partes) {
            $ip = $null
            if ($parte -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $false }
            if (-not [Net.IPAddress]::TryParse($parte, [ref] $ip)) { return $false }
        }
        return $true
    }

    function Read-Enderecos {
        while ($true) {
            $texto = Read-Host 'Endereços que podem conectar (IP ou faixa IP1-IP2, separados por vírgula)'
            $lista = @($texto.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            $invalidos = @($lista | Where-Object { -not (Test-Endereco $_) })
            if ($lista.Count -and -not $invalidos.Count) { return $lista }
            if ($invalidos.Count) { Write-Warning "Endereço inválido: $($invalidos -join ', ')" }
            else { Write-Warning 'Informe pelo menos um endereço.' }
        }
    }

    function Get-TightVncInstalado {
        $chaves = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        Get-ItemProperty -Path $chaves -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like 'TightVNC*' }
    }

    function Get-ServicoTightVnc {
        Get-CimInstance -ClassName Win32_Service |
            Where-Object { $_.PathName -like '*tvnserver.exe*' } |
            Select-Object -First 1
    }

    function Show-Situacao {
        $instalados = @(Get-TightVncInstalado)
        if (-not $instalados.Count) {
            Write-Host 'Situação: TightVNC não instalado.'
            return
        }
        foreach ($item in $instalados) { Write-Host "Situação: $($item.DisplayName) $($item.DisplayVersion) instalado." }
        $servico = Get-ServicoTightVnc
        if ($servico) { Write-Host "Serviço $($servico.Name): $($servico.State)." }
        $regra = Get-NetFirewallRule -DisplayName $NomeRegra -ErrorAction SilentlyContinue
        if ($regra) {
            $origem = ($regra | Get-NetFirewallAddressFilter).RemoteAddress -join ', '
            Write-Host "Firewall: porta $PortaVnc liberada para $origem."
        }
    }

    function Uninstall-TightVnc {
        foreach ($item in @(Get-TightVncInstalado)) {
            $codigo = $item.PSChildName
            if ($codigo -notmatch '^\{[0-9A-Fa-f-]{36}\}$') {
                throw "Não achei o código MSI de '$($item.DisplayName)'. Remova pelo Painel de Controle e rode de novo."
            }
            Write-Host "Removendo $($item.DisplayName) $($item.DisplayVersion)..."
            $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/x', $codigo, '/quiet', '/norestart') -Wait -PassThru
            if (@(0, 1605, 3010) -notcontains $p.ExitCode) {
                throw "A desinstalação terminou com o código $($p.ExitCode)."
            }
        }
    }

    function Remove-RegrasFirewall {
        # A regra criada por este script.
        Get-NetFirewallRule -DisplayName $NomeRegra -ErrorAction SilentlyContinue | Remove-NetFirewallRule
        # As regras que o instalador do TightVNC cria por conta própria, abertas para qualquer origem.
        Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue |
            Where-Object { $_.Program -like '*\tvnserver.exe' } |
            Get-NetFirewallRule -ErrorAction SilentlyContinue |
            Remove-NetFirewallRule
    }

    function New-Senha {
        # 8 caracteres, sem os que se confundem (0/O, 1/l/I). Sorteio sem viés.
        $caracteres = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'.ToCharArray()
        $limite = 256 - (256 % $caracteres.Length)
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        $byte = New-Object byte[] 1
        $senha = ''
        while ($senha.Length -lt 8) {
            $rng.GetBytes($byte)
            if ($byte[0] -lt $limite) { $senha += $caracteres[$byte[0] % $caracteres.Length] }
        }
        $rng.Dispose()
        $senha
    }

    function ConvertFrom-Seguro([Security.SecureString] $Seguro) {
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Seguro)
        try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    }

    function Read-Senha([string] $Rotulo) {
        while ($true) {
            $senha = ConvertFrom-Seguro (Read-Host "$Rotulo (8 caracteres)" -AsSecureString)
            if ($senha.Length -ne 8) {
                Write-Warning 'O TightVNC usa só os 8 primeiros caracteres: digite exatamente 8.'
                continue
            }
            if ($senha -cnotmatch '^[A-Za-z0-9!#$%*+\-.=?@_]{8}$') {
                Write-Warning 'Use letras sem acento, números e os símbolos ! # $ % * + - . = ? @ _'
                continue
            }
            $repetida = ConvertFrom-Seguro (Read-Host 'Repita a senha' -AsSecureString)
            if ($senha -cne $repetida) {
                Write-Warning 'As senhas não conferem.'
                continue
            }
            return $senha
        }
    }

    function Get-Instalador {
        if ($MsiPath) { return (Resolve-Path -LiteralPath $MsiPath).Path }

        if ($Versao -notmatch '^2\.8\.\d+$') { throw "Versão '$Versao' fora da linha 2.8." }
        $bits = if ([Environment]::Is64BitOperatingSystem) { '64bit' } else { '32bit' }
        $arquivo = "tightvnc-$Versao-gpl-setup-$bits.msi"
        $url = "https://www.tightvnc.com/download/$Versao/$arquivo"
        $destino = Join-Path $env:TEMP $arquivo

        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-Host "Baixando $url..."
        Invoke-WebRequest -Uri $url -OutFile $destino -UseBasicParsing
        $destino
    }

    function Test-Instalador([string] $Caminho) {
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $Caminho).Hash
        Write-Host "SHA-256 do instalador: $hash"

        $assinatura = Get-AuthenticodeSignature -FilePath $Caminho
        $assinante = ''
        if ($assinatura.SignerCertificate) { $assinante = $assinatura.SignerCertificate.Subject }

        if ($assinatura.Status -eq 'Valid' -and $assinante -match 'GlavSoft') {
            Write-Host 'Assinatura digital da GlavSoft conferida.'
            return
        }
        $motivo = "status $($assinatura.Status), assinante '$assinante'"
        if (-not $IgnorarAssinatura) {
            throw "A assinatura do instalador não confere ($motivo). Confira o arquivo e, se estiver certo, rode de novo com -IgnorarAssinatura."
        }
        Write-Warning "Instalando sem a assinatura da GlavSoft ($motivo), como pedido."
    }

    function Invoke-Remocao {
        Uninstall-TightVnc
        Remove-RegrasFirewall
        if (Test-Path 'HKLM:\SOFTWARE\TightVNC') { Remove-Item 'HKLM:\SOFTWARE\TightVNC' -Recurse -Force }
        Write-Host ''
        Write-Host "TightVNC removido de $env:COMPUTERNAME em $(Get-Date -Format 'dd/MM/yyyy HH:mm')." -ForegroundColor Green
    }

    function Invoke-Instalacao([string[]] $Enderecos, [bool] $Gerar, [bool] $Ocultar = $false) {
        $msi = Get-Instalador
        Test-Instalador $msi

        if ($Gerar) { $senhaAdministracao = New-Senha }
        else { $senhaAdministracao = Read-Senha 'Senha de administração, para os ajustes do TightVNC' }

        # Regras do TightVNC: ação 0 libera, 1 recusa e 2 pergunta ao usuário.
        # Sem senha de conexão, os endereços liberados recebem sempre a ação 2, e a última regra recusa o resto.
        $regras = @($Enderecos | ForEach-Object {
            if ($_ -like '*-*') { "$($_):2" } else { "$($_)-$($_):2" }
        }) + '0.0.0.0-255.255.255.255:1'

        $propriedades = @(
            'ADDLOCAL=Server',
            'SERVER_REGISTER_AS_SERVICE=1',
            'SERVER_ADD_FIREWALL_EXCEPTION=0',
            'SERVER_ALLOW_SAS=1',
            'SET_USEVNCAUTHENTICATION=1', 'VALUE_OF_USEVNCAUTHENTICATION=0',
            'SET_USECONTROLAUTHENTICATION=1', 'VALUE_OF_USECONTROLAUTHENTICATION=1',
            'SET_CONTROLPASSWORD=1', "VALUE_OF_CONTROLPASSWORD=$senhaAdministracao",
            'SET_REPEATCONTROLAUTHENTICATION=1', 'VALUE_OF_REPEATCONTROLAUTHENTICATION=1',
            'SET_ACCEPTHTTPCONNECTIONS=1', 'VALUE_OF_ACCEPTHTTPCONNECTIONS=0',
            'SET_ALLOWLOOPBACK=1', 'VALUE_OF_ALLOWLOOPBACK=0',
            'SET_IPACCESSCONTROL=1', "VALUE_OF_IPACCESSCONTROL=$($regras -join ',')",
            'SET_QUERYTIMEOUT=1', 'VALUE_OF_QUERYTIMEOUT=30',
            'SET_QUERYACCEPTONTIMEOUT=1', 'VALUE_OF_QUERYACCEPTONTIMEOUT=0',   # sem resposta, recusa: nunca trocar para 1
            'SET_RUNCONTROLINTERFACE=1', 'VALUE_OF_RUNCONTROLINTERFACE=1',
            'SET_RFBPORT=1', "VALUE_OF_RFBPORT=$PortaVnc"
        )

        try {
            # Remover antes, com a configuração antiga, garante que a senha e as regras valham:
            # elas só são gravadas numa instalação nova.
            Uninstall-TightVnc
            if (Test-Path 'HKLM:\SOFTWARE\TightVNC') { Remove-Item 'HKLM:\SOFTWARE\TightVNC' -Recurse -Force }

            Write-Host "Instalando o TightVNC $Versao..."
            $argumentos = @('/i', "`"$msi`"", '/quiet', '/norestart') + $propriedades
            $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList $argumentos -Wait -PassThru
            if (@(0, 3010) -notcontains $p.ExitCode) {
                throw "A instalação terminou com o código $($p.ExitCode)."
            }
        }
        finally {
            $argumentos = $null
            $propriedades = $null
        }

        $servico = Get-ServicoTightVnc
        if (-not $servico) { throw 'O serviço do TightVNC não apareceu depois da instalação.' }
        if ($servico.State -ne 'Running') { Start-Service -Name $servico.Name }

        Remove-RegrasFirewall
        New-NetFirewallRule -DisplayName $NomeRegra `
            -Description 'Assistência remota com TightVNC, só dos endereços liberados. Criada pelo setup.ps1.' `
            -Direction Inbound -Protocol TCP -LocalPort $PortaVnc -RemoteAddress $Enderecos `
            -Action Allow -Profile Any | Out-Null

        $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
            ForEach-Object { $_.IPAddress }) -join ', '

        Write-Host ''
        Write-Host "TightVNC $Versao instalado em $env:COMPUTERNAME ($ips), em $(Get-Date -Format 'dd/MM/yyyy HH:mm')." -ForegroundColor Green
        Write-Host "Porta $PortaVnc, aberta só para $($Enderecos -join ', ')."
        Write-Host 'Conexão sem senha: o usuário precisa aceitar cada conexão (30 segundos para responder).'
        if ($Ocultar) { Write-Host 'Ajustes pelo ícone da bandeja: travados, porque ninguém sabe a senha de administração.' }
        else { Write-Host 'Ajustes: ícone do TightVNC na bandeja, com a senha de administração (pedida a cada ajuste).' }
        Write-Host ''
        if ($Ocultar) {
            Write-Host 'Senha de administração gerada e não mostrada. Para mudar a configuração, rodar este script de novo.'
        }
        elseif ($Gerar) {
            Write-Host "Senha de administração: $senhaAdministracao" -ForegroundColor Yellow
            Write-Host 'Guarde no cofre agora. Ela não é mostrada de novo.'
        }
        else {
            Write-Host 'Guarde a senha de administração no cofre.'
        }
        $senhaAdministracao = $null
    }

    # ------------------------------------------------------------ Início

    try {
        # Primeiro de tudo: sem administrador, não faz nada aqui e abre uma janela de administrador.
        if (-not (Test-Administrador)) { Start-Administrador $PSBoundParameters; return }

        if (-not $Interativo) {
            if ($Remover) { Invoke-Remocao; return }
            if (-not $PermitirDe) { throw 'Informe -PermitirDe com os endereços que podem conectar.' }
            $invalidos = @($PermitirDe | Where-Object { -not (Test-Endereco $_) })
            if ($invalidos.Count) { throw "Endereço inválido: $($invalidos -join ', ')" }
            Invoke-Instalacao -Enderecos $PermitirDe -Gerar ($GerarSenha.IsPresent -or $OcultarSenha.IsPresent) -Ocultar $OcultarSenha.IsPresent
            return
        }

        Write-Host ''
        Write-Host 'TightVNC Server - assistência remota' -ForegroundColor Cyan
        Show-Situacao
        Write-Host ''
        Write-Host '1) Instalar ou reconfigurar'
        Write-Host '2) Remover'
        Write-Host '0) Sair'
        switch ((Read-Host 'Escolha').Trim()) {
            '1' {
                $enderecos = Read-Enderecos
                $gerar = Read-SimNao 'Gerar a senha de administração automaticamente?'
                Write-Host ''
                Write-Host "Liberar: $($enderecos -join ', '). Conexão sem senha, e o usuário aceita cada conexão."
                if (Read-SimNao 'Instalar agora? Um TightVNC já instalado será removido antes.') {
                    Invoke-Instalacao -Enderecos $enderecos -Gerar $gerar
                }
            }
            '2' {
                if (Read-SimNao 'Remover o TightVNC deste computador?' $false) { Invoke-Remocao }
            }
            default { Write-Host 'Nada feito.' }
        }
    }
    catch {
        Write-Host "Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
    }

    # ============================================================================================================

    $resultado = [ordered]@{}
    $iniciada = $false
    $transcrito = $false
    $erroGeral = $false
    $enviado = $false

    # A rodada completa: o log, as partes e o resumo. Roda com ponto (. $Rodada), no escopo daqui: o que ela muda nas
    # variáveis vale no fim. No modo silencioso, só os avisos e as mensagens são desviados para o log (3>&1 6>&1). A
    # saída de erro não é desviada: desviada, uma linha que um programa escreve no stderr derrubaria a parte.
    $Rodada = {
        if ($Silencioso) { Write-Host "Preparação de $env:COMPUTERNAME, $(Get-Date -Format 'dd/MM/yyyy HH:mm'), conta $env:USERDOMAIN\$env:USERNAME" }
        if ($Resto) { throw "Parâmetro desconhecido: $($Resto -join ' '). Os parâmetros de uma parte vão com -Parte." }

        # Daqui em diante, tudo vai para o log.
        if ($EnviarLogPara -and $EnviarLogPara -notmatch '^https://\S+$') { throw '-EnviarLogPara precisa de uma URL https.' }
        New-PastaProtegida $PastaLog
        $novoLog = Join-Path $PastaLog ('{0}-{1:yyyyMMdd-HHmmss}.log' -f $env:COMPUTERNAME, (Get-Date))
        # Arquivo que já existe faz parar, nos dois casos.
        if ($Silencioso) {
            New-Item -ItemType File -Path $novoLog | Out-Null
            if ($LinhasLog.Count) { Add-Content -LiteralPath $novoLog -Value $LinhasLog.ToArray() -Encoding UTF8 }
        }
        else { Start-Transcript -Path $novoLog -NoClobber | Out-Null; $transcrito = $true }
        $arquivoLog = $novoLog

        if ($Interativo) {
            Write-Host ''
            Write-Host 'Preparar o computador' -ForegroundColor Cyan
            Write-Host 'Deixe em branco o que não for para fazer.'
            $Dhcp = [switch] (Read-SimNao 'Passar para DHCP as placas de rede com IP fixo?' $false)
            $RemoverOpenVpn = [switch] (Read-SimNao 'Remover o OpenVPN, se estiver instalado?' $false)
            $FortiClient = (Read-Host 'Link do instalador do FortiClient VPN (instala só se não houver nenhum FortiClient)').Trim().Trim('"')
            $GlpiServidor = (Read-Host 'URL https do GLPI').Trim().Trim('"')
            if ($GlpiServidor) { $GlpiTag = (Read-Host 'Etiqueta do inventário').Trim() }
            $PapelDeParede = (Read-Host 'Link da imagem do papel de parede').Trim().Trim('"')
            if ($PapelDeParede) { $Bloquear = [switch] (Read-SimNao 'Bloquear o papel de parede, para o usuário não trocar?') }
            $texto = (Read-Host 'TightVNC: endereços que podem conectar (IP ou faixa IP1-IP2, separados por vírgula)').Trim()
            $VncPermitirDe = @($texto.Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        }

        $partes = @()
        if ($Dhcp) { $partes += 'rede no DHCP' }
        if ($RemoverOpenVpn) { $partes += 'remoção do OpenVPN' }
        if ($FortiClient) { $partes += 'FortiClient VPN (se não houver)' }
        if ($GlpiServidor) { $partes += 'GLPI Agent' }
        if ($PapelDeParede) { $partes += 'papel de parede' }
        if ($VncPermitirDe) { $partes += 'TightVNC' }
        if (-not $partes.Count) { throw 'Nada para fazer: informe -Dhcp, -RemoverOpenVpn, -FortiClient, -GlpiServidor, -PapelDeParede ou -VncPermitirDe.' }
        $Progresso.Total = $partes.Count + [int] [bool] $EnviarLogPara

        if ($Interativo) {
            Write-Host ''
            Write-Host "Vai instalar ou reconfigurar: $($partes -join ', ')."
            if (-not (Read-SimNao 'Continuar?')) { Write-Host 'Nada feito.'; return }
        }

        # Primeiro a rede: o inventário sai com o IP novo. Se o DHCP não responder, o rede-dhcp.ps1 volta o IP fixo.
        if ($Dhcp) {
            Invoke-Parte 'Rede: IP fixo para DHCP' 'rede-dhcp' { param($s) & $s -Aplicar }
            $resultado['Rede no DHCP'] = Test-Dhcp
            Show-Progresso 'Esperando a rede voltar'
            Wait-Rede
        }
        # Antes do inventário, para ele já sair sem o OpenVPN.
        if ($RemoverOpenVpn) {
            Invoke-Parte 'Remoção do OpenVPN' 'remover-openvpn' { param($s) & $s -Aplicar }
            $resultado['OpenVPN removido'] = Test-OpenVpn
        }
        # Depois do OpenVPN e antes do inventário, para ele já sair com o FortiClient.
        if ($FortiClient) {
            Invoke-Parte 'FortiClient VPN' 'forticlient' { param($s) & $s -Instalador $FortiClient }
            $resultado['FortiClient VPN'] = Test-FortiClient
        }
        if ($GlpiServidor) {
            Invoke-Parte 'GLPI Agent' 'glpi-agent' { param($s) & $s -Servidor $GlpiServidor -Tag $GlpiTag }
            $resultado['GLPI Agent'] = Test-Glpi
        }
        if ($PapelDeParede) {
            Invoke-Parte 'Papel de parede' 'papel-de-parede' {
                param($s)
                if ($Bloquear) { & $s -Imagem $PapelDeParede -Bloquear }
                else { & $s -Imagem $PapelDeParede }
            }
            $resultado['Papel de parede'] = Test-PapelDeParede
        }
        # A senha de administração do TightVNC é gerada e não aparece: quem roda é o usuário.
        if ($VncPermitirDe) {
            Invoke-Parte 'TightVNC' 'tightvnc' { param($s) & $s -PermitirDe $VncPermitirDe -OcultarSenha }
            $resultado['TightVNC'] = Test-TightVnc
        }

        Write-Host ''
        Write-Host "==== Resumo de $env:COMPUTERNAME, $(Get-Date -Format 'dd/MM/yyyy HH:mm')" -ForegroundColor Cyan
        foreach ($nomeParte in $resultado.Keys) {
            if ($resultado[$nomeParte]) { Write-Host "  ok     $nomeParte" -ForegroundColor Green }
            else { Write-Host "  FALHOU $nomeParte (o motivo está acima)" -ForegroundColor Red }
        }
        $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
            ForEach-Object { $_.IPAddress }) -join ', '
        Write-Host "  IP do computador: $ips"
    }

    try {
        # Primeiro de tudo: sem administrador, não faz nada aqui e abre uma janela de administrador.
        if (-not (Test-Administrador)) { Start-Administrador $PSBoundParameters; return }

        # Uma parte sozinha, com os parâmetros dela, sem log nem resumo.
        if ($Parte) {
            $parametros = ConvertTo-Parametros $Resto
            # O PowerShell aceita o começo do nome de um parâmetro: o -Remover de uma parte chega aqui como
            # -RemoverOpenVpn, e o -Bloquear do papel de parede chega como o -Bloquear daqui. Esses voltam para a parte.
            foreach ($chave in @($PSBoundParameters.Keys)) {
                if (@('Parte', 'Resto') -contains $chave) { continue }
                $destino = if ($chave -eq 'RemoverOpenVpn') { 'Remover' } else { $chave }
                $parametros[$destino] = $PSBoundParameters[$chave]
            }
            & $Codigos[$Parte] @parametros
            return
        }

        $iniciada = $true
        if ($Silencioso) {
            try { $Host.UI.RawUI.WindowTitle = 'Preparando o computador' } catch { }
            Show-Progresso 'Começando'
            . $Rodada 3>&1 6>&1 | ForEach-Object { Add-LinhaLog (ConvertTo-TextoLog $_) }
        }
        else { . $Rodada }
    }
    catch {
        $erroGeral = $true
        Write-Mensagem "Erro: $($_.Exception.Message)" 'Red'
    }
    finally {
        if ($transcrito) { try { Stop-Transcript | Out-Null } catch { } }
        if ($iniciada) {
            if ($arquivoLog) { Write-Mensagem "Log: $arquivoLog" }
            # No modo silencioso, o log vai mesmo sem o arquivo (a pasta pode ter sido recusada): o suporte fica sabendo.
            if ($EnviarLogPara -match '^https://\S+$' -and ($arquivoLog -or $Silencioso)) {
                $Progresso.Passo = $Progresso.Total
                Show-Progresso 'Enviando o relatório ao suporte'
                $texto = if ($Silencioso) { $LinhasLog -join "`r`n" }
                         else { "$(Get-Content -LiteralPath $arquivoLog -Raw -Encoding UTF8 -ErrorAction SilentlyContinue)" }
                $enviado = Send-Log -Url $EnviarLogPara -Texto $texto -Arquivo $arquivoLog -Resultado $resultado
            }
        }
        # A única mensagem do modo silencioso na tela.
        if ($iniciada -and $Silencioso) {
            Hide-Progresso
            if ($erroGeral) { Microsoft.PowerShell.Utility\Write-Host 'Não deu para preparar o computador. Avise o suporte.' -ForegroundColor Red }
            elseif (-not $enviado) { Microsoft.PowerShell.Utility\Write-Host 'Terminou, mas o relatório não chegou ao suporte. Avise o suporte.' -ForegroundColor Yellow }
            else { Microsoft.PowerShell.Utility\Write-Host 'Pronto. O relatório foi para o suporte.' -ForegroundColor Green }
        }
    }
} @args
