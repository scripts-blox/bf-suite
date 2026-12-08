# Blox Fruits Suite

Script de automação para Blox Fruits com interface própria, modo seguro e watchdog de sessão.

## Uso

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/SEU_USER/bf-suite/main/bf_suite.lua"))()
```

Troque `SEU_USER` pelo seu usuário. Se o executor estiver servindo cache velho, adicione `?v=4` ao fim da URL.

## Recursos

- Auto Farm, Auto Quest, Auto Chest, Auto Fruit, Auto Attack
- ESP de inimigos, baús e frutas com distância em tempo real
- Auto Stats por nível, Anti AFK, persistência de config em JSON
- Safe Mode: movimento por `Humanoid:MoveTo` em vez de teleporte
- Watchdog: pausa os toggles após 45 minutos de sessão contínua

## Requisitos

- Executor com `getgenv()` e `HttpGet`
- Opcionais: `writefile`/`readfile` (config), `fireproximityprompt` (baús e frutas)

## Superfície de ban

| vetor | tratamento |
|---|---|
| delta de posição | `tp_cooldown`, `tp_max_delta`, walk por padrão |
| spam de remote | rate limit global + máquina de estado de quest |
| `AddPoint` em rajada | só gasta quando o nível sobe |
| arrastar mobs | desligado por padrão, `bring_max` e raio limitados |
| sessão 24/7 | watchdog pausa em 45 min |

O executor em si é a maior superfície: anti-cheat client-side (Hyperion) não é visível ao script.

## Derivação por update

Se o farm parar de mover, o primeiro suspeito é o remote `CommF_` — `resolve_remotes()` procura as variantes conhecidas. O segundo é o nome da quest em `QUESTS`, que depende do nível lido via `Cousin, "Check"`.

Use o botão **Diagnóstico** na aba Settings para ver o estado em runtime.
