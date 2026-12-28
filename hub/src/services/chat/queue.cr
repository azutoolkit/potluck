module Potluck
  # Who is answered next. A fixed number of answers is written at a time; the rest wait in line, people who share a
  # computer before the others, and within each group whoever came first.
  class ChatQueue
    @free : Int32
    @lock = Mutex.new
    @first = Deque(::Channel(Nil)).new
    @second = Deque(::Channel(Nil)).new

    class_getter shared : ChatQueue { new(Settings.chat_slots) }

    def initialize(slots : Int32)
      @free = {slots, 1}.max
    end

    # Runs the block when it is this caller's turn. *waiting* gets the number of people ahead, now and then; when it says
    # false the caller gave up, and the block does not run. Returns whether it ran.
    def turn(sharing : Bool, every : Time::Span = 1.second, waiting : Int32 -> Bool = ->(_ahead : Int32) { true }, & : ->) : Bool
      return false unless enter(sharing, every, waiting)
      begin
        yield
      ensure
        leave
      end
      true
    end

    def ahead(ticket : ::Channel(Nil)) : Int32
      @lock.synchronize do
        @first.index(ticket) || (@second.index(ticket).try { |place| place + @first.size }) || 0
      end
    end

    private def enter(sharing : Bool, every : Time::Span, waiting : Int32 -> Bool) : Bool
      ticket = ::Channel(Nil).new(1)
      @lock.synchronize do
        if @free > 0
          @free -= 1
          return true
        end
        (sharing ? @first : @second) << ticket
      end
      loop do
        return gave_up(ticket) unless waiting.call(ahead(ticket))
        select
        when ticket.receive
          return true
        when timeout(every)
        end
      end
    rescue ex
      gave_up(ticket) if ticket
      raise ex
    end

    # The turn may have come at the same moment: then it goes to the next one.
    private def gave_up(ticket : ::Channel(Nil)) : Bool
      mine = @lock.synchronize { !(@first.delete(ticket) || @second.delete(ticket)) }
      leave if mine
      false
    end

    private def leave : Nil
      @lock.synchronize do
        if ticket = @first.shift? || @second.shift?
          ticket.send(nil)
        else
          @free += 1
        end
      end
    end
  end
end
