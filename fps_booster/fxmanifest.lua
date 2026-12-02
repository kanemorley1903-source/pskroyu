fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'fps_booster'
author 'pskroyu'
description 'Client side frame governor: lowers ambient traffic and pedestrians while the game stutters, restores them when it is calm'
version '1.0.0'

shared_scripts {
    'config.lua',
}

client_scripts {
    'client/governor.lua',
    'client/main.lua',
}
