// SPDX-License-Identifier: Apache-2.0

import FP
import TCP

/// The client's state next to its connection layer's, so one `scan` threads both: bytes are
/// opened by the layer before the protocol reads them, and sealed after the protocol writes them,
/// in order.
/// What the session's fold consumes: the application's actions, and the connection's inputs.
enum RTSPLayeredInput<Control: Sendable>: Sendable {
    case action(RTSPClientAction<Control>)
    case client(RTSPClientInput)
}

struct RTSPLayered<LayerState: Sendable>: Sendable {
    var client: RTSPClientState
    var layer: LayerState

    typealias Step<A> = Stateful<RTSPLayered, A>

    static var clientLens: Lens<RTSPLayered, RTSPClientState> { CoreFP.lens(\.client) }
    static var layerLens: Lens<RTSPLayered, LayerState> { CoreFP.lens(\.layer) }

    /// ``RTSPClientMachine/step(_:)`` with `layer` around it.
    static func step<Control>(
        _ layer: ByteStreamLayer<LayerState, TCPError>,
        control: @escaping @Sendable (Control) -> Stateful<LayerState, Void>
    ) -> @Sendable (RTSPLayeredInput<Control>) -> Step<[RTSPClientCommand]> {
        { input in
            switch input {
            case let .action(.request(request)):
                client(.request(request), layer)
            case let .action(.layer(action)):
                layerLens.zoom(control(action)).map { [] }
            case let .client(.received(bytes)):
                layerLens.zoom(layer.inbound(bytes)) >>- { opened in
                    switch opened {
                    case let .success(plain): client(.received(plain), layer)
                    case let .failure(error): .pure([.fail(.connection(error))])
                    }
                }
            case let .client(other):
                client(other, layer)
            }
        }
    }

    /// The protocol's step, with every write passed through the layer.
    static func client(_ input: RTSPClientInput, _ layer: ByteStreamLayer<LayerState, TCPError>) -> Step<[RTSPClientCommand]> {
        clientLens.zoom(RTSPClientMachine.step(input)) >>- { commands in
            commands.reduce(Step<[RTSPClientCommand]>.pure([])) { sealed, command in
                sealed >>- { done in seal(command, layer).map { done + [$0] } }
            }
        }
    }

    static func seal(_ command: RTSPClientCommand, _ layer: ByteStreamLayer<LayerState, TCPError>) -> Step<RTSPClientCommand> {
        switch command {
        case let .send(bytes):
            layerLens.zoom(layer.outbound(bytes)).map { result in
                switch result {
                case let .success(sealed): .send(sealed)
                case let .failure(error): .fail(.connection(error))
                }
            }
        default:
            .pure(command)
        }
    }
}
