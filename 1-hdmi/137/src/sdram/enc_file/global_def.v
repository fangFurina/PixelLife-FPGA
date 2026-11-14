


`define   DATA_WIDTH                        32
`define   ADDR_WIDTH                        21
`define   DM_WIDTH                          4

`define   ROW_WIDTH                        11
`define   BA_WIDTH                        2

// Parenthesize macro expressions: textual expansion of A/B/C changes A/(B/C).
// Counter includes zero: terminal 3905 means 3906 clocks (31.248 us).
`define   SDR_CLK_PERIOD                   (1000000000/125000000)
`define   SELF_REFRESH_INTERVAL            (64000000/`SDR_CLK_PERIOD/(2**(`ROW_WIDTH))-1)

