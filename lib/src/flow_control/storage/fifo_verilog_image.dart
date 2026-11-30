// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fifo_verilog_image.dart
// Shared SystemVerilog FIFO execution image tasks.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Emits the common FIFO image tasks for the supplied ordered state registers.
String fifoVerilogImageTasks({
  required String identity,
  required int depth,
  required int dataWidth,
  required int addressWidth,
  required List<String> clocks,
  required List<({String name, int width})> registers,
}) {
  final clockValues = clocks.join(',');
  final phaseCheck = clocks.indexed.map((entry) {
    final (index, clock) = entry;
    return r'$isunknown('
        '$clock) || (phase[$index]=="0" && $clock!==1\'b0) || '
        '(phase[$index]=="1" && $clock!==1\'b1)';
  }).join(' ||\n          ');
  final phaseValidation = clocks.indexed
      .map((entry) => '(phase[${entry.$1}]!="0" && phase[${entry.$1}]!="1")')
      .join(' || ');
  return '''
  logic [${dataWidth - 1}:0] loaded_words [0:${depth - 1}];
  logic loaded_present [0:${depth - 1}];
  ${registers.map((r) => 'logic [${r.width - 1}:0] loaded_${r.name};').join('\n  ')}
  task automatic save_execution(input string path);
    integer fd, count, error_code;
    reg [1023:0] error_message;
    begin
      if (${clocks.map((c) => '\$isunknown($c)').join(' || ')})
        \$fatal(1,"FIFO image requires known clocks");
      fd=\$fopen(path,"w");
      if (fd==0) \$fatal(1,"Cannot open FIFO image for writing");
      count=0;
      for (integer i=0; i<$depth; i=i+1) if (present[i]) count=count+1;
      \$fwrite(fd,"RHCL_FIFO_EXEC_V1 $identity ${clocks.map((_) => '%b').join()} %0d\\n",$clockValues,count);
      for (integer i=0; i<$depth; i=i+1)
        if (present[i]) \$fwrite(fd,"%b %b\\n",$addressWidth'(i),words[i]);
      ${registers.map((r) => '\$fwrite(fd,"%b\\n",${r.name});').join('\n      ')}
      error_code=\$ferror(fd,error_message); \$fclose(fd);
      if (error_code!=0) \$fatal(1,"Cannot write FIFO image: %s",error_message);
    end
  endtask

  task automatic load_execution(input string path);
    integer fd, status, count, digit, index;
    string magic, cfg, phase, count_text, address_text, data_text, bits, extra;
    logic [${addressWidth - 1}:0] address_value;
    begin
      fd=\$fopen(path,"r");
      if (fd==0) \$fatal(1,"Cannot open FIFO image for reading");
      status=\$fscanf(fd,"%s %s %s %s",magic,cfg,phase,count_text);
      if (status!=4 || magic!="RHCL_FIFO_EXEC_V1" || cfg!="$identity" ||
          phase.len()!=${clocks.length} || $phaseValidation ||
          count_text.len()==0 ||
          (count_text.len()>1 && count_text[0]=="0"))
        \$fatal(1,"Invalid FIFO execution header");
      if ($phaseCheck)
        \$fatal(1,"FIFO clock phase does not match");
      count=0;
      for (integer i=0; i<count_text.len(); i=i+1) begin
        if (count_text[i]<"0" || count_text[i]>"9")
          \$fatal(1,"Invalid FIFO word count");
        digit=count_text[i]-"0";
        if (count>${depth ~/ 10} ||
            (count==${depth ~/ 10} && digit>${depth % 10}))
          \$fatal(1,"Invalid FIFO word count");
        count=count*10+digit;
      end
      for (integer i=0; i<$depth; i=i+1) begin
        loaded_present[i]=0; loaded_words[i]='z;
      end
      for (integer i=0; i<count; i=i+1) begin
        status=\$fscanf(fd,"%s %s",address_text,data_text);
        if (status!=2 || address_text.len()!=$addressWidth ||
            data_text.len()!=$dataWidth) \$fatal(1,"Invalid FIFO word");
        for (integer j=0; j<$addressWidth; j=j+1)
          if (address_text[j]!="0" && address_text[j]!="1")
            \$fatal(1,"Invalid FIFO address");
        status=\$sscanf(address_text,"%b",address_value);
        if (status!=1 || address_value > $addressWidth'(${depth - 1}))
          \$fatal(1,"FIFO address out of range");
        index=address_value;
        if (loaded_present[index]) \$fatal(1,"Duplicate FIFO address");
        validate_bits(data_text,$dataWidth,1);
        status=\$sscanf(data_text,"%b",loaded_words[index]);
        if (status!=1) \$fatal(1,"Invalid FIFO payload");
        loaded_present[index]=1;
      end
      ${registers.map((r) => '''
      status=\$fscanf(fd,"%s",bits);
      validate_bits(bits,${r.width},status);
      status=\$sscanf(bits,"%b",loaded_${r.name});
      if (status!=1) \$fatal(1,"Invalid FIFO register");
      ''').join()}
      status=\$fscanf(fd,"%s",extra);
      if (status==1 || !\$feof(fd)) \$fatal(1,"Trailing FIFO image data");
      \$fclose(fd);
      for (integer i=0; i<$depth; i=i+1) begin
        words[i]=loaded_words[i]; present[i]=loaded_present[i];
      end
      ${registers.map((r) => '${r.name}=loaded_${r.name};').join('\n      ')}
    end
  endtask
  task automatic validate_bits(input string bits, input integer width, status);
    begin
      if (status!=1 || bits.len()!=width) \$fatal(1,"Invalid FIFO register");
      for (integer i=0; i<width; i=i+1)
        if (bits[i]!="0" && bits[i]!="1" && bits[i]!="x" &&
            bits[i]!="X" && bits[i]!="z" && bits[i]!="Z")
          \$fatal(1,"Invalid FIFO register bit");
    end
  endtask
''';
}
