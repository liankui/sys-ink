const std = @import("std");
const EpdConfig = @import("epdconfig.zig").EpdConfig;

const log = std.log.scoped(.epd);

pub const EPD_WIDTH = 128;
pub const EPD_HEIGHT = 296;
pub const EPD_BUFFER_SIZE = (EPD_WIDTH / 8) * EPD_HEIGHT;

pub const EPD = struct {
    config: *EpdConfig,
    allocator: std.mem.Allocator,
    width: u16 = EPD_WIDTH,
    height: u16 = EPD_HEIGHT,

    const Command = enum(u8) {
        PANEL_SETTING = 0x00,
        POWER_OFF = 0x02,
        POWER_ON = 0x04,
        DEEP_SLEEP = 0x07,
        DATA_START_TRANSMISSION_1 = 0x10,
        DISPLAY_REFRESH = 0x12,
        DATA_START_TRANSMISSION_2 = 0x13,
        VCOM_AND_DATA_INTERVAL = 0x50,
        RESOLUTION_SETTING = 0x61,
        GET_STATUS = 0x71,
    };

    pub fn init(allocator: std.mem.Allocator, config: *EpdConfig) EPD {
        return .{
            .config = config,
            .allocator = allocator,
        };
    }

    fn reset(self: *EPD) !void {
        try self.config.digitalWrite(EpdConfig.RST_PIN, 1);
        EpdConfig.delayMs(200);
        try self.config.digitalWrite(EpdConfig.RST_PIN, 0);
        EpdConfig.delayMs(2);
        try self.config.digitalWrite(EpdConfig.RST_PIN, 1);
        EpdConfig.delayMs(200);
    }

    fn sendCommand(self: *EPD, command: Command) !void {
        try self.config.digitalWrite(EpdConfig.DC_PIN, 0);
        try self.config.digitalWrite(EpdConfig.CS_PIN, 0);
        try self.config.spiWrite(&[_]u8{@intFromEnum(command)});
        try self.config.digitalWrite(EpdConfig.CS_PIN, 1);
    }

    fn sendCommandArgs(self: *EPD, command: Command, args: []const u8) !void {
        try self.sendCommand(command);
        if (args.len > 0) try self.sendDataSlice(args);
    }

    fn sendDataSlice(self: *EPD, data: []const u8) !void {
        try self.config.digitalWrite(EpdConfig.DC_PIN, 1);
        try self.config.digitalWrite(EpdConfig.CS_PIN, 0);
        try self.config.spiWrite(data);
        try self.config.digitalWrite(EpdConfig.CS_PIN, 1);
    }

    fn readBusy(self: *EPD) !void {
        log.debug("e-Paper busy", .{});

        const timeout_ms: u64 = 30_000;
        var ts: std.os.linux.timespec = undefined;
        _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
        const start_ms: u64 = @as(u64, @intCast(ts.sec)) * 1000 + @as(u64, @intCast(ts.nsec)) / 1_000_000;

        try self.sendCommand(.GET_STATUS);
        while (try self.config.digitalRead(EpdConfig.BUSY_PIN) == 0) {
            try self.sendCommand(.GET_STATUS);

            _ = std.os.linux.clock_gettime(.MONOTONIC, &ts);
            const now_ms: u64 = @as(u64, @intCast(ts.sec)) * 1000 + @as(u64, @intCast(ts.nsec)) / 1_000_000;
            const elapsed = now_ms - start_ms;
            if (elapsed > timeout_ms) {
                log.err("Timeout waiting for e-Paper (busy for {} ms)", .{elapsed});
                return error.EpdBusyTimeout;
            }

            EpdConfig.delayMs(200);
        }

        log.debug("e-Paper busy release", .{});
    }

    pub fn reInit(self: *EPD) !void {
        try self.reset();

        try self.sendCommand(.POWER_ON);
        try self.readBusy();

        try self.sendCommandArgs(.PANEL_SETTING, &[_]u8{ 0x0F, 0x89 });
        try self.sendCommandArgs(.RESOLUTION_SETTING, &[_]u8{ 0x80, 0x01, 0x28 });
        try self.sendCommandArgs(.VCOM_AND_DATA_INTERVAL, &[_]u8{0x77});
    }

    pub fn initDisplay(self: *EPD) !void {
        try self.config.moduleInit();
        try self.reInit();
    }

    fn writeSolid(self: *EPD, color: u8) !void {
        var chunk_buf: [128]u8 = undefined;
        @memset(&chunk_buf, ~color);

        var remaining: usize = EPD_BUFFER_SIZE;
        while (remaining > 0) {
            const size = @min(remaining, chunk_buf.len);
            try self.sendDataSlice(chunk_buf[0..size]);
            remaining -= size;
        }
    }

    fn writeImage(self: *EPD, image: []const u8) !void {
        var chunk_buf: [128]u8 = undefined;
        var offset: usize = 0;

        while (offset < EPD_BUFFER_SIZE) {
            const size = @min(EPD_BUFFER_SIZE - offset, chunk_buf.len);
            for (image[offset .. offset + size], 0..) |byte, i| {
                chunk_buf[i] = ~byte;
            }
            try self.sendDataSlice(chunk_buf[0..size]);
            offset += size;
        }
    }

    fn refresh(self: *EPD) !void {
        try self.sendCommand(.DISPLAY_REFRESH);
        EpdConfig.delayMs(200);
        try self.readBusy();
    }

    pub fn clear(self: *EPD, color: u8) !void {
        try self.sendCommand(.DATA_START_TRANSMISSION_1);
        try self.writeSolid(color);

        try self.sendCommand(.DATA_START_TRANSMISSION_2);
        try self.writeSolid(color);

        try self.refresh();
    }

    pub fn display(self: *EPD, image: []const u8) !void {
        try self.sendCommand(.DATA_START_TRANSMISSION_1);
        try self.writeImage(image[0..EPD_BUFFER_SIZE]);

        try self.sendCommand(.DATA_START_TRANSMISSION_2);
        try self.writeImage(image[0..EPD_BUFFER_SIZE]);

        try self.refresh();
    }

    pub fn displayBase(self: *EPD, image: []const u8) !void {
        try self.display(image);
    }

    pub fn displayPartial(self: *EPD, image: []const u8) !void {
        try self.display(image);
    }

    pub fn displayPartialWindow(self: *EPD, image: []const u8, x: u16, y: u16, width: u16, height: u16) !void {
        _ = x;
        _ = y;
        _ = width;
        _ = height;
        try self.display(image);
    }

    pub fn sleep(self: *EPD) !void {
        try self.sendCommand(.POWER_OFF);
        try self.readBusy();
        try self.sendCommandArgs(.DEEP_SLEEP, &[_]u8{0xA5});
        EpdConfig.delayMs(2000);
    }
};
