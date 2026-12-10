// The Swift package builds the money rules as their own module so the server can use them.
// The iOS project compiles both folders into one module, where there is nothing to import.
#if canImport(FinancasCore)
@_exported import FinancasCore
#endif
