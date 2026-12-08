>>SOURCE FORMAT IS FREE
*> =====================================================================
*> wasi.cob -- the WASI preview1 "operating system", in COBOL.
*>
*> wasi-libc is a real C library (musl underneath). It bottoms out in a
*> handful of imports from the host. Normally the host is a WebAssembly
*> runtime. Here, the host is COBOL. printf() formats a string in C,
*> compiled to COBOL, then calls fd_write, which is this file, which
*> DISPLAYs it. Every byte of "Hello, world" passes through here.
*>
*> Args arrive in CC-ARG, pointers index CC-MEM, the result is an errno
*> in CC-RET (0 = success). Program names are the C names, plus c_. WASI errno values: 8 EBADF, 52 ENOSYS,
*> 70 ESPIPE.
*> =====================================================================

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FDN-WRITE AS "c___imported_wasi_snapshot_preview1_fd_write".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 FDN     USAGE BINARY-LONG SIGNED.
01 I      USAGE BINARY-LONG SIGNED.
01 IOV    USAGE BINARY-DOUBLE SIGNED.
01 BUF    USAGE BINARY-DOUBLE SIGNED.
01 LEN    USAGE BINARY-DOUBLE SIGNED.
01 TOTAL  USAGE BINARY-DOUBLE SIGNED.
PROCEDURE DIVISION.
    *> fd_write(fd, iovs, iovs_len, *nwritten)
    MOVE CC-ARG(1) TO FDN
    IF FDN NOT = 1 AND FDN NOT = 2
        MOVE 8 TO CC-RET
        GOBACK
    END-IF
    MOVE 0 TO TOTAL
    PERFORM VARYING I FROM 0 BY 1 UNTIL I >= CC-ARG(3)
        COMPUTE IOV = CC-ARG(2) + I * 8
        MOVE CC-MEM(IOV + 1:4) TO T32B
        MOVE T32 TO BUF
        MOVE CC-MEM(IOV + 5:4) TO T32B
        MOVE T32 TO LEN
        IF LEN > 0
            IF FDN = 1
                DISPLAY CC-MEM(BUF + 1:LEN) WITH NO ADVANCING
            ELSE
                DISPLAY CC-MEM(BUF + 1:LEN) UPON SYSERR WITH NO ADVANCING
            END-IF
            ADD LEN TO TOTAL
        END-IF
    END-PERFORM
    MOVE TOTAL TO T32
    MOVE T32B TO CC-MEM(CC-ARG(4) + 1:4)
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-FDN-WRITE.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FDN-READ AS "c___imported_wasi_snapshot_preview1_fd_read".
*> stdin, byte-exact. ACCEPT (and ASSIGN TO KEYBOARD) are line-oriented:
*> they eat newlines, CRs and a final unterminated line. A record-sequential
*> file of ONE-BYTE RECORDS on /dev/stdin hands over every byte as it is,
*> and never seeks, so pipes work too. A read returns after a newline
*> (a short read, as POSIX allows), so an interactive program gets its
*> line without waiting for a full buffer.
ENVIRONMENT DIVISION.
INPUT-OUTPUT SECTION.
FILE-CONTROL.
    SELECT STDIN-F ASSIGN TO DYNAMIC STDIN-PATH
        ORGANIZATION IS SEQUENTIAL
        FILE STATUS IS STDIN-ST.
DATA DIVISION.
FILE SECTION.
FD STDIN-F.
01 STDIN-BYTE PIC X.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 STDIN-PATH PIC X(16) VALUE "/dev/stdin".
01 STDIN-ST   PIC XX.
01 STDIN-STATE PIC X VALUE "C".
   88 STDIN-CLOSED VALUE "C".
   88 STDIN-OPEN   VALUE "O".
   88 STDIN-EOF    VALUE "E".
01 I      USAGE BINARY-LONG SIGNED.
01 IOV    USAGE BINARY-DOUBLE SIGNED.
01 BUF    USAGE BINARY-DOUBLE SIGNED.
01 LEN    USAGE BINARY-DOUBLE SIGNED.
01 J      USAGE BINARY-DOUBLE SIGNED.
01 TOTAL  USAGE BINARY-DOUBLE SIGNED.
01 DONE   PIC X.
PROCEDURE DIVISION.
    *> fd_read(fd, iovs, iovs_len, *nread)
    IF CC-ARG(1) NOT = 0
        MOVE 8 TO CC-RET
        GOBACK
    END-IF
    IF STDIN-CLOSED
        OPEN INPUT STDIN-F
        IF STDIN-ST NOT = "00"
            *> no stdin at all (closed): read as end of file
            SET STDIN-EOF TO TRUE
        ELSE
            SET STDIN-OPEN TO TRUE
        END-IF
    END-IF
    MOVE 0 TO TOTAL
    MOVE "N" TO DONE
    PERFORM VARYING I FROM 0 BY 1 UNTIL I >= CC-ARG(3) OR DONE = "Y"
        COMPUTE IOV = CC-ARG(2) + I * 8
        MOVE CC-MEM(IOV + 1:4) TO T32B
        MOVE T32 TO BUF
        MOVE CC-MEM(IOV + 5:4) TO T32B
        MOVE T32 TO LEN
        PERFORM VARYING J FROM 0 BY 1 UNTIL J >= LEN OR DONE = "Y"
            IF NOT STDIN-OPEN
                MOVE "Y" TO DONE
            ELSE
                READ STDIN-F
                    AT END
                        CLOSE STDIN-F
                        SET STDIN-EOF TO TRUE
                        MOVE "Y" TO DONE
                    NOT AT END
                        MOVE STDIN-BYTE TO CC-MEM(BUF + J + 1:1)
                        ADD 1 TO TOTAL
                        IF STDIN-BYTE = X"0A"
                            MOVE "Y" TO DONE
                        END-IF
                END-READ
            END-IF
        END-PERFORM
    END-PERFORM
    MOVE TOTAL TO T32
    MOVE T32B TO CC-MEM(CC-ARG(4) + 1:4)
    MOVE 0 TO CC-RET
    GOBACK.

*> proc_exit calls this, so libcob doesn't warn about an "implicit CLOSE"
*> of stdin when a program exits before reading all of it.
ENTRY "cobolc_stdin_close".
    IF STDIN-OPEN
        CLOSE STDIN-F
        SET STDIN-CLOSED TO TRUE
    END-IF
    GOBACK.
END PROGRAM W-FDN-READ.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FDN-SEEK AS "c___imported_wasi_snapshot_preview1_fd_seek".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> stdio streams are not seekable
    MOVE 70 TO CC-RET
    GOBACK.
END PROGRAM W-FDN-SEEK.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FDN-CLOSE AS "c___imported_wasi_snapshot_preview1_fd_close".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-FDN-CLOSE.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FDN-FDSTAT-GET AS "c___imported_wasi_snapshot_preview1_fd_fdstat_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> fds 0-2 are character devices with no seek/tell rights: a tty.
    *> (So musl line-buffers stdout, like a terminal.)
    IF CC-ARG(1) < 0 OR CC-ARG(1) > 2
        MOVE 8 TO CC-RET
        GOBACK
    END-IF
    MOVE LOW-VALUES TO CC-MEM(CC-ARG(2) + 1:24)
    MOVE 2 TO T8
    MOVE T8B TO CC-MEM(CC-ARG(2) + 1:1)
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-FDN-FDSTAT-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FDN-PRESTAT-GET AS "c___imported_wasi_snapshot_preview1_fd_prestat_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> no preopened directories: there is no filesystem, only COBOL
    MOVE 8 TO CC-RET
    GOBACK.
END PROGRAM W-FDN-PRESTAT-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FDN-PRESTAT-DIR-NAME AS "c___imported_wasi_snapshot_preview1_fd_prestat_dir_name".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 8 TO CC-RET
    GOBACK.
END PROGRAM W-FDN-PRESTAT-DIR-NAME.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-ENVIRON-SIZES-GET AS "c___imported_wasi_snapshot_preview1_environ_sizes_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 0 TO T32
    MOVE T32B TO CC-MEM(CC-ARG(1) + 1:4)
    MOVE T32B TO CC-MEM(CC-ARG(2) + 1:4)
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-ENVIRON-SIZES-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-ENVIRON-GET AS "c___imported_wasi_snapshot_preview1_environ_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-ENVIRON-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-ARGS-SIZES-GET AS "c___imported_wasi_snapshot_preview1_args_sizes_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 0 TO T32
    MOVE T32B TO CC-MEM(CC-ARG(1) + 1:4)
    MOVE T32B TO CC-MEM(CC-ARG(2) + 1:4)
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-ARGS-SIZES-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-ARGS-GET AS "c___imported_wasi_snapshot_preview1_args_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-ARGS-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-RANDOM-GET AS "c___imported_wasi_snapshot_preview1_random_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
01 I      USAGE BINARY-DOUBLE SIGNED.
01 B      USAGE BINARY-LONG SIGNED.
01 T8U    USAGE BINARY-CHAR UNSIGNED.
01 T8UB REDEFINES T8U PIC X.
PROCEDURE DIVISION.
    *> random_get(buf, len): stack-protector canaries, mostly
    PERFORM VARYING I FROM 1 BY 1 UNTIL I > CC-ARG(2)
        COMPUTE B = FUNCTION RANDOM * 256
        MOVE B TO T8U
        MOVE T8UB TO CC-MEM(CC-ARG(1) + I:1)
    END-PERFORM
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-RANDOM-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-CLOCK-TIME-GET AS "c___imported_wasi_snapshot_preview1_clock_time_get".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> nanoseconds since midnight. It's always today in COBOL.
    COMPUTE T64 = FUNCTION SECONDS-PAST-MIDNIGHT * 1000000000
    MOVE T64B TO CC-MEM(CC-ARG(3) + 1:8)
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-CLOCK-TIME-GET.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-POLL-ONEOFF AS "c___imported_wasi_snapshot_preview1_poll_oneoff".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 52 TO CC-RET
    GOBACK.
END PROGRAM W-POLL-ONEOFF.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-SCHED-YIELD AS "c___imported_wasi_snapshot_preview1_sched_yield".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-SCHED-YIELD.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-PROC-EXIT AS "c___imported_wasi_snapshot_preview1_proc_exit".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> close first: a CALL overwrites RETURN-CODE with the callee's
    CALL "cobolc_stdin_close"
    MOVE CC-ARG(1) TO RETURN-CODE
    STOP RUN
    GOBACK.
END PROGRAM W-PROC-EXIT.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-PATH-OPEN AS "c___imported_wasi_snapshot_preview1_path_open".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> no filesystem: ENOENT
    MOVE 44 TO CC-RET
    GOBACK.
END PROGRAM W-PATH-OPEN.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FD-RENUMBER AS "c___imported_wasi_snapshot_preview1_fd_renumber".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 8 TO CC-RET
    GOBACK.
END PROGRAM W-FD-RENUMBER.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-FD-FDSTAT-SET-FLAGS AS "c___imported_wasi_snapshot_preview1_fd_fdstat_set_flags".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-FD-FDSTAT-SET-FLAGS.

IDENTIFICATION DIVISION.
PROGRAM-ID. W-CLOCK AS "c_clock".
DATA DIVISION.
WORKING-STORAGE SECTION.
COPY "cobolc-abi.cpy".
PROCEDURE DIVISION.
    *> clock(): CPU time is not a concept we have. Always the dawn of time.
    MOVE 0 TO CC-RET
    GOBACK.
END PROGRAM W-CLOCK.
