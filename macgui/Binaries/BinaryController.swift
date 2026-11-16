import Cocoa

class BinaryController: NSObject {

    var task: Process?
    var outputPipe : Pipe = Pipe()
    var isRunning : Bool = false
    var outputText : String = ""
    var group: DispatchGroup?

     // MARK: -

    func runBinary(binary:String, arguments:[String]) {
        
        isRunning = true
        
        let taskQueue = DispatchQueue.global(qos: DispatchQoS.QoSClass.background)
        
        taskQueue.async {
            
            self.task = Process()
            if self.stopRequested {
                // stopped before the program was started: there is nothing to end
                DispatchQueue.main.async {
                    self.isRunning = false
                    self.group?.leave()
                }
                return
            }
            self.task!.launchPath = binary
            self.task!.arguments = arguments
            self.task!.terminationHandler = {
                task in
                DispatchQueue.main.async(execute: {
        
                    self.isRunning = false
                    if let group = self.group {
                        group.leave()
                    }
                    print(self.outputText)
                })
            }
            self.captureStandardOutput(currentTask:self.task!)

            self.task!.launch()

            self.task!.waitUntilExit()
        }
    }

    func captureStandardOutput(currentTask:Process) {
      
        // create a Pipe and attache it to currentTask's standard output
        outputPipe = Pipe()
        currentTask.standardOutput = outputPipe

        // Pipe has two properties: fileHandleForReading and fileHandleForWriting.
        // These are NSFileHandle objects. The fileHandleForReading is used to read
        //the data in the pipe. You call waitForDataInBackgroundAndNotify on it to
        //use a separate background thread to check for available data
        outputPipe.fileHandleForReading.waitForDataInBackgroundAndNotify()

        // Whenever data is available, waitForDataInBackgroundAndNotify notifies
        // you by calling the block of code you register with NSNotificationCenter
        // to handle NSFileHandleDataAvailableNotification.
        NotificationCenter.default.addObserver(forName: NSNotification.Name.NSFileHandleDataAvailable, object: outputPipe.fileHandleForReading , queue: nil) {
            
            notification in

            // get the data as an NSData object and convert it to a string
            let output = self.outputPipe.fileHandleForReading.availableData
            let outputString = String(data: output, encoding: String.Encoding.utf8) ?? ""

            // On the main thread, append the string from the previous step to
            // the end of the text in outputText and scrolls the text area so
            // that the user can see the latest output as it arrives. This must
            // be on the main thread, like all UI and user interaction.
            DispatchQueue.main.async(execute: {
                let previousOutput = self.outputText
                let nextOutput = previousOutput + "\n" + outputString
                self.outputText = nextOutput
                //print(self.outputText)
            })

            // Repeat the call to wait for data in the background. This creates
            // a loop that will continually wait for available data, process that
            // data, wait for available data, and so on.
            self.outputPipe.fileHandleForReading.waitForDataInBackgroundAndNotify()
        }
    }

    func pauseBinary() {
    
    }

    /// Whether the program was told to stop, rather than ending by itself.
    private(set) var stopRequested = false

    /// End the program. It is asked to end (SIGTERM, which a program can attend to), and if it
    /// is still running a moment later it is ended outright. The termination handler runs as
    /// it does when the program ends by itself.
    func stopBinary() {
        stopRequested = true
        guard let task = task, task.isRunning else { return }
        task.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            if task.isRunning { kill(task.processIdentifier, SIGKILL) }
        }
    }
}
