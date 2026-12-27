function integer reference_ils(input integer z);
begin
case (z)
    2,4,8,16,32,64,128,256: reference_ils = 0;
    3,6,12,24,48,96,192,384: reference_ils = 1;
    5,10,20,40,80,160,320: reference_ils = 2;
    7,14,28,56,112,224: reference_ils = 3;
    9,18,36,72,144,288: reference_ils = 4;
    11,22,44,88,176,352: reference_ils = 5;
    13,26,52,104,208: reference_ils = 6;
    15,30,60,120,240: reference_ils = 7;
    default: reference_ils = -1;
endcase
end
endfunction
