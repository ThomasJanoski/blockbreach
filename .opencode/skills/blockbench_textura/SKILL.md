---
name: blockbench_textura
description: Use somente depois do blockout 3D aprovado, quando precisar criar texturas, aplicar paleta de cores limpa em modelos voxel ou exportar em .glb/.fbx para o Roblox Studio.
---

# Texturização Limpa & Exportação para Roblox Studio

## Por que evitar textura gerada aleatória
No estilo Voxel/BattleBit no Roblox Studio, texturas cheias de ruído ficam borradas (mipmapping) e deixam modelos parecerem papelão. Prefira **cores sólidas limpas com variação sutil de contraste** (ex: metal escuro, metal médio, detalhe emissivo).

## Fluxo de Pintura no Blockbench MCP
1. Trabalhe somente após a geometria (`blockout`) estar aprovada visualmente.
2. Crie uma textura de paleta simples (ex: 16x16 ou 32x32) com blocos de cor bem definidos para o tema tático:
   - Metal Escuro (`#1E242B`)
   - Cinza Tático (`#3B4450`)
   - Aço Claro (`#6B7785`)
   - Lente / Vidro (`#1D6FE8`)
   - LED Seguro (`#00E5A3`) / Alerta (`#FF3B5C`)
   - Detalhe Madeira / Latão (`#8C6239` / `#D4A359`)
3. Aplique a textura aos cubos desejados e ajuste os mapeamentos UV para que cada peça/face aponte para dentro do bloco de cor correspondente (sem pegar borda de outra cor, evitando sangramento de pixel).
4. Se o modelo for para um objeto com LED dinâmico no Roblox (`led_camera`, `tela`), lembre que no Roblox Studio essa peça separada pode receber `Material = Neon` e `Color` controlada via Luau.

## Verificação e Exportação
1. Tire um screenshot em 3/4 após pintar para confirmar que nenhuma face ficou com cor trocada ou esticada.
2. Salve o arquivo editável `.bbmodel` em `assets_blockbench/`.
3. Quando solicitado, exporte em `.glb` (ou `.fbx`) na mesma pasta `assets_blockbench/`, mantendo os grupos separados para o Importador 3D do Roblox Studio preservar a hierarquia e os pivôs.