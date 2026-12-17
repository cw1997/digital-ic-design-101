# Copyright 2025 LibreLane Contributors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

source $::env(SCRIPTS_DIR)/openroad/common/set_global_connections.tcl
set_global_connections

puts "\[INFO\] Generating padring…"

set block [ord::get_db_block]
set units [$block getDefUnits]

# Pad Placement Algorithm
#
# For all sides:
#
# 1. Sum up all pad widths for the side
# 2. If that value is larger than the side, throw an error
# 3. Subtract that value from the side width
# 4. Divide this value with the number of pads for this side + 1
# 5. Round this value to the minimum site width (this is the spacing between pads)
# 6. Multiply this value with the number of pads for this side minus one, subtract this value from the side width
# 7. Divide this value by two, this is the spacing from pads to corners
# 8. Throw an error if this spacing is not a multiple of the minimum site width

# LibreLane only exports DIE_AREA to this step when it is explicitly set in the
# configuration.  With FP_SIZING=relative (and no DIE_AREA), the variable does
# not exist even though the floorplan has already established a die boundary.
# Fall back to the OpenROAD block boundary so a custom pad ring works in both
# absolute and relative sizing modes.
if { [info exists ::env(DIE_AREA)] && [llength $::env(DIE_AREA)] >= 4 } {
    set DIE_HEIGHT [expr {[lindex $::env(DIE_AREA) 3] - [lindex $::env(DIE_AREA) 1]}]
    set DIE_WIDTH [expr {[lindex $::env(DIE_AREA) 2] - [lindex $::env(DIE_AREA) 0]}]
} else {
    set die_boundary [$block getBoundary]
    set DIE_HEIGHT [expr {([$die_boundary getYMax] - [$die_boundary getYMin]) / double($units)}]
    set DIE_WIDTH [expr {([$die_boundary getXMax] - [$die_boundary getXMin]) / double($units)}]
    puts "\[INFO\] DIE_AREA not in environment; using floorplan die bounding box (${DIE_WIDTH} x ${DIE_HEIGHT} um)."
}

# Get pad and corner site
set pad_site [pad::find_site $::env(PAD_SITE_NAME)]
set pad_corner_site [pad::find_site $::env(PAD_CORNER_SITE_NAME)]

if { $pad_site == "NULL" } {
    puts stderr "\[ERROR\] No pad site $::env(PAD_SITE_NAME) found."
    exit 1
}

if { $pad_corner_site == "NULL" } {
    puts stderr "\[ERROR\] No pad corner site $::env(PAD_CORNER_SITE_NAME) found."
    exit 1
}

if { [$pad_site getClass] != "PAD" } {
    puts stderr "\[ERROR\] Wrong class for pad site $::env(PAD_SITE_NAME): [$pad_site getClass] (expected PAD)."
    exit 1
}

if { [$pad_corner_site getClass] != "PAD" } {
    puts stderr "\[ERROR\] Wrong class for pad corner site $::env(PAD_CORNER_SITE_NAME): [$pad_corner_site getClass] (expected PAD)."
    exit 1
}

set pad_site_width [expr double([$pad_site getWidth]) / $units]
set pad_site_height [expr double([$pad_site getHeight]) / $units]

set pad_corner_site_width [expr double([$pad_corner_site getWidth]) / $units]
set pad_corner_site_height [expr double([$pad_corner_site getHeight]) / $units]

puts "\[INFO\] $::env(PAD_SITE_NAME): $pad_site_width μm by $pad_site_height μm"
puts "\[INFO\] $::env(PAD_CORNER_SITE_NAME): $pad_corner_site_width μm by $pad_corner_site_height μm"

# Make IO sites.  LibreLane's stock pad_cfg.tcl leaves the rotations at the
# OpenROAD defaults, which mirror sky130 pads and make adjacent power rails
# disagree.  sky130 needs R180 on all three rows (same as the zerosoc
# reference padring), so this project keeps its own copy of the script.
make_io_sites \
    -horizontal_site $::env(PAD_SITE_NAME) \
    -vertical_site $::env(PAD_SITE_NAME) \
    -corner_site $::env(PAD_CORNER_SITE_NAME) \
    -offset $::env(PAD_EDGE_SPACING) \
    -rotation_horizontal R180 \
    -rotation_vertical R180 \
    -rotation_corner R180

set sides {PAD_SOUTH PAD_EAST PAD_NORTH PAD_WEST}
set vertical_sides [list PAD_EAST PAD_WEST]
set horizontal_sides [list PAD_SOUTH PAD_NORTH]
set row_names [dict create PAD_SOUTH IO_SOUTH PAD_EAST IO_EAST PAD_NORTH IO_NORTH PAD_WEST IO_WEST]

foreach side $sides {
    puts "Placing pads for $side…"
    set sum_of_cell_widths 0
    
    foreach inst_name $::env($side) {
        if { [set inst [$block findInst $inst_name]] == "NULL" } {
            puts stderr "\[ERROR\] No instance $inst_name found."
            exit 1
        }
        set master_name [[$inst getMaster] getName]
        
        # Convert to micrometer
        set width  [expr [[$inst getMaster] getWidth] / $units]
        set height [expr [[$inst getMaster] getHeight] / $units]
        
        puts "$master_name: $width $height"
        incr sum_of_cell_widths $width
    }

    puts "The sum of cell widths for $side: $sum_of_cell_widths"
    
    # Get the available space for the side
    set side_width 0
    if {[lsearch -exact $horizontal_sides $side] >= 0} {
        set horizontal_side_width [expr ($DIE_WIDTH - $::env(PAD_EDGE_SPACING) * 2 - $pad_corner_site_width * 2)]
        puts "horizontal_side_width: $horizontal_side_width"
        set side_width $horizontal_side_width
    }
    if {[lsearch -exact $vertical_sides $side] >= 0} {
        set vertical_side_width [expr ($DIE_HEIGHT - $::env(PAD_EDGE_SPACING) * 2 - $pad_corner_site_height * 2)]
        puts "vertical_side_width: $vertical_side_width"
        set side_width $vertical_side_width
    }
    
    if {$sum_of_cell_widths > $side_width} {
        puts "\[Error\] Sum of cell widths for $side is larger than the width of this side."
        exit 1
    }

    set space_for_fill [expr $side_width - $sum_of_cell_widths]
    puts "space_for_fill: $space_for_fill"

    set space_between_pads [expr $space_for_fill / ([llength $::env($side)] + 1)]
    puts "space_between_pads: $space_between_pads"
    
    # Round to minimum site width (min. filler)
    set space_between_pads_min_filler [expr round(floor($space_between_pads / $pad_site_width) * $pad_site_width * 1000) / 1000]
    puts "space_between_pads_min_filler: $space_between_pads_min_filler"

    # The spacing for the pads on the side (the remaining space)
    set space_side [expr round(($space_for_fill - $space_between_pads_min_filler * ([llength $::env($side)] - 1)) / 2 * 1000) / 1000]
    
    if { $space_side != round(floor($space_side / $pad_site_width) * $pad_site_width * 1000) / 1000 } {
        puts "\[Error\] The remaining area for the pads on the side ($space_side) is not divisible by the minimum site width (minimum filler: $pad_site_width)."
        exit 1
    }
    
    # Get the start position for each side
    set cur_pos 0.0
    if {[lsearch -exact $horizontal_sides $side] >= 0} {
        set cur_pos [expr $cur_pos + $space_side + $::env(PAD_EDGE_SPACING) + $pad_corner_site_width]
    }
    if {[lsearch -exact $vertical_sides $side] >= 0} {
        set cur_pos [expr $cur_pos + $space_side + $::env(PAD_EDGE_SPACING) + $pad_corner_site_height]
    }
    
    # For all instances
    foreach inst_name $::env($side) {
        if { [set inst [$block findInst $inst_name]] == "NULL" } {
            puts stderr "\[ERROR\] No instance $instance_name found."
            exit 1
        }
        set master_name [[$inst getMaster] getName]
        
        # Convert to micrometer
        set width  [expr [[$inst getMaster] getWidth] / $units]
        set height [expr [[$inst getMaster] getHeight] / $units]
        
        # Place the pads        
        place_pad -row [dict get $row_names $side] -location $cur_pos $inst_name -master $master_name
        
        # Increment current position
        set cur_pos [expr $cur_pos + $space_between_pads_min_filler + $width]
    }
}

puts "\[INFO\] Placing corner cells…"

# Place corner cells
place_corners $::env(PAD_CORNER)

puts "\[INFO\] Placing filler cells…"

# Place filler cells
place_io_fill -row IO_NORTH {*}$::env(PAD_FILLERS)
place_io_fill -row IO_SOUTH {*}$::env(PAD_FILLERS)
place_io_fill -row IO_WEST {*}$::env(PAD_FILLERS)
place_io_fill -row IO_EAST {*}$::env(PAD_FILLERS)

puts "\[INFO\] Connecting ring signals…"

# Connect the ring signals
connect_by_abutment

# Place bondpads (if needed)
if { [info exists ::env(PAD_BONDPAD_NAME)] } {
    puts "\[INFO\] Placing bondpads…"
    
    foreach side $sides {
        foreach inst_name $::env($side) {
            if { [set inst [$block findInst $inst_name]] == "NULL" } {
                puts stderr "\[ERROR\] No instance $inst_name found."
                exit 1
            }
            set master_name [[$inst getMaster] getName]

            dict for {master_regex offset} $::env(PAD_BONDPAD_OFFSETS) {
                set offset_x [lindex $offset 0]
                set offset_y [lindex $offset 1]
                
                if {[regexp $master_regex $master_name match]} {
                    puts "\[INFO\] Placing bondpad $::env(PAD_BONDPAD_NAME) for $inst_name of type $master_name at offset ($offset_x, $offset_y)…"
                    place_bondpad -bond $::env(PAD_BONDPAD_NAME) $inst_name -offset [list $offset_x $offset_y]
                }
            }
        }
    }
}

# Place io terminals (if needed)
if { [info exists ::env(PAD_PLACE_IO_TERMINALS)] } {
    puts "\[INFO\] Placing I/O terminals…"
    
    foreach side $sides {
        foreach inst_name $::env($side) {
            if { [set inst [$block findInst $inst_name]] == "NULL" } {
                puts stderr "\[ERROR\] No instance $inst_name found."
                exit 1
            }
            set master_name [[$inst getMaster] getName]
    
            # Try to find the master in PAD_PLACE_IO_TERMINALS
            foreach master_pin $::env(PAD_PLACE_IO_TERMINALS) {
            
                # Split the master name and the pin name
                set parts [split $master_pin /]
                set check_master_name [lindex $parts 0]
                set pin_name [lindex $parts 1]
                
                # Found a match, place the terminal
                if {$master_name == $check_master_name} {
                    place_io_terminals $inst_name/$pin_name
                    break
                }
            }
        }
    }
}

# -----------------------------------------------------------------------------
# Bridge the core VCCD/VSSD rails into the pad ring.
#
# The standard-cell PDN nets (vccd_core / vssd_core) reach the VCCD/VSSD pins
# of every pad, but the pad-ring rails live on the west/east/north/south cells
# at the die edge and are not touched by the core stripes.  OpenROAD's
# add_pdn_ring -connect_to_pads does not bridge sky130 R90 pad pins in this
# flow, so add one short met3 strap per core supply from the west supply pad's
# met3 pin shape to the core-ring met4 vertical strap, joined by an M3M4 via.
#
# The ring coordinates below match OpenROAD.GeneratePDN's PDK defaults used by
# config.yaml (PDN_CORE_RING_VOFFSET=6, PDN_CORE_RING_VWIDTH=1.6,
# PDN_CORE_RING_VSPACING=1.7).  Update them if those PDN settings change.
# -----------------------------------------------------------------------------
proc bridge_pad_supply_to_ring {block net_name inst_name pin_name ring_x} {
    set tech [$block getTech]
    set inst [$block findInst $inst_name]
    if { $inst == "NULL" } {
        puts stderr "\[ERROR\] bridge: no instance $inst_name found."
        exit 1
    }
    set iterm [$inst findITerm $pin_name]
    if { $iterm == "NULL" } {
        puts stderr "\[ERROR\] bridge: no pin $pin_name on $inst_name."
        exit 1
    }

    # Pick the lowest met3 shape of the pad pin (the pad is rotated 90° on the
    # west side, so its met3 strap reaches the pad's core-facing edge).
    set best_xmax -1
    set best_rect ""
    foreach geom [::odb::dbITerm_getGeometries $iterm] {
        set layer [lindex $geom 0]
        if { [::odb::dbTechLayer_getName $layer] ne "met3" } {
            continue
        }
        set rect [lindex $geom 1]
        set xmax [::odb::Rect_xMax $rect]
        set ymin [::odb::Rect_yMin $rect]
        if { $xmax > $best_xmax || ($xmax == $best_xmax && ($best_rect == "" || $ymin < [::odb::Rect_yMin $best_rect])) } {
            set best_xmax $xmax
            set best_rect $rect
        }
    }
    if { $best_rect == "" } {
        puts stderr "\[ERROR\] bridge: no met3 geometry on $inst_name/$pin_name."
        exit 1
    }

    # Snap the strap edges and via centre to the 5 nm manufacturing grid
    # (10 dbu here) so Magic and KLayout stream-out produce identical shapes
    # for the XOR comparison.
    set x_start [expr {int(round(($best_xmax - 3000) / 10.0)) * 10}]
    set x_end [expr {$ring_x + 400}]
    set y_mid [expr {int(round((([::odb::Rect_yMin $best_rect] + [::odb::Rect_yMax $best_rect]) / 2.0) / 10.0)) * 10}]
    set y_lo [expr {$y_mid - 600}]
    set y_hi [expr {$y_mid + 600}]

    set net [$block findNet $net_name]
    if { $net == "NULL" } {
        puts stderr "\[ERROR\] bridge: no net $net_name found."
        exit 1
    }
    set met3 [$tech findLayer met3]
    set via [$tech findVia M3M4_PR]
    if { $via == "NULL" } {
        puts stderr "\[ERROR\] bridge: no M3M4_PR via in the technology."
        exit 1
    }
    set swire [::odb::dbSWire_create $net "ROUTED"]
    ::odb::dbSBox_create $swire $met3 $x_start $y_lo $x_end $y_hi "STRIPE"
    ::odb::dbSBox_create $swire $via $ring_x $y_mid "STRIPE"
    puts "\[INFO\] Bridged $net_name: $inst_name/$pin_name met3 ($x_start,$y_lo)-($x_end,$y_hi) -> ring X=$ring_x via=($ring_x,$y_mid)."
}

set core_rect [$block getCoreArea]
set core_llx [::odb::Rect_xMin $core_rect]
set vccd_ring_x [expr {$core_llx - round((6.0 + 1.6 / 2.0) * $units)}]
set vssd_ring_x [expr {$vccd_ring_x - round((1.6 + 1.7) * $units)}]
puts "\[INFO\] Adding pad-ring to core-ring supply bridges…"
bridge_pad_supply_to_ring $block vccd_core u_pad_vccd VCCD $vccd_ring_x
bridge_pad_supply_to_ring $block vssd_core u_pad_vssd VSSD $vssd_ring_x

# Remove io rows to avoid causing confusion with the other tools
puts "\[INFO\] Removing I/O rows…"
remove_io_rows
