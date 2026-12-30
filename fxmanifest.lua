fx_version 'cerulean'
game 'gta5'
lua54 'yes'

author 'saber2k'
description 'Stop Sticks: throwable and reelable stopsticks'

shared_script 'config.lua'
client_script 'client/client.lua'
server_scripts { 'server/integration.lua', 'server/server.lua' }

dependency 'ox_target'

data_file 'DLC_ITYP_REQUEST' 'stream/stopsticks.ytyp'

files { 'metas/*.meta' }
data_file 'WEAPON_METADATA_FILE' 'metas/weaponarchetypes.meta'
data_file 'WEAPON_ANIMATIONS_FILE' 'metas/weaponanimations.meta'
data_file 'PED_PERSONALITY_FILE' 'metas/pedpersonality.meta'
data_file 'WEAPONINFO_FILE' 'metas/weapons.meta'
