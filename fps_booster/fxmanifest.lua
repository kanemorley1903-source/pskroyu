fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fps_booster'
author 'pskroyu'
description 'Lag detection and frame governor: watches frames, network and server, and lowers ambient traffic and pedestrians while the game is struggling'
version '1.0.0'

shared_scripts {
    'config.lua',
}

server_scripts {
    'server/monitor.lua',
}

client_scripts {
    'client/governor.lua',
    'client/probe.lua',
    'client/main.lua',
}
