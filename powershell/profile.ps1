# Shared PowerShell profile, dot-sourced by the per-host profiles that
# setup-windows.ps1 writes (Windows PowerShell 5.1 and PowerShell 7).

# An org-managed model default replaces settings.json's model at startup and drops contextTier.
# Explicit flags take precedence, so new sessions get the saved model and tier as flags.
# Subcommands and resumed sessions pass through untouched.
function copilot {
    $exe = Get-Command copilot -CommandType Application -ErrorAction Stop | Select-Object -First 1
    $copilotHome = if ($env:COPILOT_HOME) { $env:COPILOT_HOME } else { Join-Path $HOME '.copilot' }
    $settingsPath = Join-Path $copilotHome 'settings.json'

    $isSubcommand = $args.Count -gt 0 -and -not "$($args[0])".StartsWith('-')
    $hasExplicit = @($args | Where-Object { "$_" -match '^(-r|--resume|--continue|--model|--context)(=|$)' }).Count -gt 0
    $extra = @()
    if (-not $isSubcommand -and -not $hasExplicit -and (Test-Path -LiteralPath $settingsPath)) {
        $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
        if ($settings.model) { $extra += '--model', $settings.model }
        if ($settings.contextTier) { $extra += '--context', $settings.contextTier }
    }
    & $exe.Source @extra @args
}
