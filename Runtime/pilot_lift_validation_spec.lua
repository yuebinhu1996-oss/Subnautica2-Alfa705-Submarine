-- Blender and Unreal use opposite Y axes. These positions are Unreal hull-local centimeters.
local center = {X=391.5378,Y=0.3117,Z=169.1523}
return {
    stroke_cm=45,
    duration=2.2,
    upper_center=center,
    lower_center=center,
    neutral_tolerance_cm=2,
    neutral_pitch=-8,
    neutral_yaw=146,
    boarding_pawn_center={X=475,Y=0,Z=135},
    boarding_exit={X=535,Y=82,Z=98},
    seat_pawn_center={X=392,Y=0,Z=135},
}