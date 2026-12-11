local mp = require 'mp'
local properties = {'hwdec-current','video-out-params/pixelformat','display-fps','estimated-display-fps','container-fps','decoder-frame-drop-count','frame-drop-count','mistimed-frame-count','vo-delayed-frame-count','avsync'}
mp.add_periodic_timer(1, function()
  if not mp.get_property_number('time-pos') then return end
  local values = {string.format('time=%.2f', mp.get_property_number('time-pos', 0))}
  for _, name in ipairs(properties) do
    values[#values+1] = name .. '=' .. mp.get_property(name, '-')
  end
  mp.msg.info(table.concat(values, ' '))
end)
