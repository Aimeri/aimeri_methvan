fx_version 'cerulean'
game 'gta5'
lua54 'yes'

author 'Aimeri'
description 'Server-controlled mobile lab vehicle rental and production for roleplay.'
version '2.0.3'

ui_page 'web/index.html'
shared_scripts {
    '@ox_lib/init.lua',
    'bridge_import.lua',
    'config.lua',
    'shared/smoke_config.lua'
}
server_scripts { 'server/integrations.lua', 'server/smoke.lua', 'server/main.lua' }
client_scripts { 'client/integrations.lua', 'client/smoke.lua', 'client/main.lua' }
files { 'web/index.html', 'web/style.css', 'web/app.js' }
dependencies { '/onesync', 'ox_lib', 'aimeri_bridge' }
