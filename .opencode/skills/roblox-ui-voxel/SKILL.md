---
name: roblox-ui-voxel
description: Use ao criar ou ajustar qualquer interface (HUD stealth, medidor de suspeita, tela do Tablet de hacking, menu de lobby, inventário/peso do loot) no Roblox Studio.
---

# Padrões de Interface (UI) — Estilo Tático Voxel

## Regras de Layout (Proibido posicionamento "no chute")
- Use **sempre `Scale`** (`UDim2.fromScale`) para posicionamento e dimensionamento principal; evite `Offset` fixo em pixels para containers principais.
- Todo container de lista/grade/botões DEVE usar `UIListLayout` ou `UIGridLayout`, junto com `UIPadding` e `UIFlexItem` quando precisar de distribuição responsiva.
- Use `UIAspectRatioConstraint` em ícones, quadrados, retículas e cards para não distorcer em telas ultrawide ou celulares.
- Para imagens e ícones estilo pixel/voxel, defina sempre `ResampleMode = Enum.ResamplerMode.Pixelated`.

## Identidade Visual (Tokens Fixos)
- Fundo principal: `#0F1419` (transparência ~0.15)
- Painéis secundários: `#1B2430` com borda `UIStroke` 1–2px em `#2E3D4F`
- Acento Furtivo / Seguro: `#00E5A3`
- Acento Alerta / Suspeita: `#FFB020`
- Acento Perigo / Combate: `#FF3B5C`
- Texto primário: `#F2F6FA` | Secundário: `#8FA3B8`
- Fonte padrão: `Enum.Font.RobotoMono` ou `Enum.Font.Code` para sensação tática/terminal.

## Validação Visual
Após montar ou alterar a UI, verifique em proporções 16:9 (1920x1080 / 1280x720) e 16:10 se nenhum texto vaza do container (`TextScaled = true` sempre acompanhado de `UITextSizeConstraint`).