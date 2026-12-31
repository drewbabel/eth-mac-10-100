# Captured frames

The `.pcap` files are copied unchanged from the test traces of [Zeek](https://github.com/zeek/zeek/tree/13366d62d5eff903623ccc9bd00491f438098b85/testing/btest/Traces), under the licence in [LICENSE](LICENSE).

`decode.csv` is what `tshark` 4.6.9 decoded from them, one row per frame. Each row came from

```sh
tshark -r <file> -o ip.check_checksum:TRUE -o ip.defragment:FALSE \
  -T fields -E occurrence=f -E separator=, \
  -e frame.number -e frame.len -e frame.cap_len -e eth.type -e ip.version -e ip.hdr_len \
  -e ip.checksum.status -e ip.src -e ip.dst -e ip.proto -e ip.flags.mf -e ip.frag_offset \
  -e ip.len -e udp.srcport -e udp.dstport -e udp.length
```

`tb/packet_parser_ref.py` stops if its model and a row disagree, then sends every frame to the parser.
