open_lib croc_lib
copy_block -from_block croc_lib:croc_soc_03_place -to_block croc_soc -force
open_block croc_lib:croc_soc
puts "INST COUNT: [sizeof_collection [get_cells -hierarchical -filter is_hierarchical==false]]"
save_block
exit
