import CheapshotCore

extension CLIIO {
    /// This output, with the old name in messages and help when the program was started as
    /// `cheapshot` (see `CalledName`). `path` is argv[0].
    public func calledAs(_ path: String?) -> CLIIO {
        guard CalledName.isOld(path) else { return self }
        var io = self
        let (out, err, tryOut, tryErr) = (self.out, self.err, self.tryOut, self.tryErr)
        io.out = { out(CalledName.output($0, version: cheapshotVersion)) }
        io.err = { err(CalledName.message($0)) }
        if let tryOut { io.tryOut = { tryOut(CalledName.output($0, version: cheapshotVersion)) } }
        if let tryErr { io.tryErr = { tryErr(CalledName.message($0)) } }
        return io
    }
}
